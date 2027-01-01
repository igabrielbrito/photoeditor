import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Janela principal: barra lateral de vidro (macOS 26) + conteúdo.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var searchText = ""
    @State private var room = WindowRoom()

    /// Com a tela de análise do evento visível, o brilho segue a análise dele.
    /// Em qualquer outra tela, acende enquanto o app trabalha: aprendendo com
    /// exemplos ou correções, treinando e avaliando, importando presets,
    /// reanalisando ou refazendo a seleção.
    private var glowState: GlowState {
        let policy = model.glowPolicy
        guard case let .session(id)? = model.selection, let progress = model.jobs[id],
              progress.isRunning || progress.phase == .done else {
            return model.workGlow
        }
        let live = model.live[id]
        let tempo: Double = progress.phase == .copying
            ? min(1, (live?.copySpeed ?? 60_000_000) / 150_000_000)
            : min(1, (live?.rate ?? 2) / 8)
        return GlowState(active: true, settled: progress.phase == .done, tempo: tempo, pulses: live?.pulses ?? 0, policy: policy)
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar(searchText: searchText)
                .navigationSplitViewColumnWidth(min: Columns.sidebar.lowerBound, ideal: 240, max: Columns.sidebar.upperBound)
        } detail: {
            detail
        }
        .environment(room)
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { room.measured(window: $0) }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Buscar eventos")
        .sheet(item: $model.importRequest) { request in
            ImportSheet(request: request)
        }
        .confirmationDialog(
            model.leavingLesson?.question ?? "",
            isPresented: Binding(get: { model.leavingLesson != nil }, set: { if !$0 { model.leavingLesson = nil } }),
            presenting: model.leavingLesson
        ) { lesson in
            Button("Usar no Perfil") { model.remove(lesson, using: Set(lesson.parts)) }
            Button("Só Neste Evento") { model.remove(lesson, using: []) }
            Button("Cancelar", role: .cancel) {}
        } message: { lesson in
            Text("\(lesson.text) Depois que o evento sair da lista, o app não pergunta mais.")
        }
        .appAlert(model)
        .sheet(isPresented: Bindable(model.updater).isPresented) {
            UpdateSheet()
        }
        .overlay(alignment: .bottomTrailing) {
            if model.selection != .profiles, model.training != nil || model.learning != nil {
                BackgroundWorkHUD()
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: model.training != nil || model.learning != nil)
        .onChange(of: model.isWorking) { wasWorking, working in
            if wasWorking && !working { model.settleWorkGlow() }
        }
        .task(id: model.isReady) {
            guard model.isReady, Demo.opensWindow else { return }
            // Só depois de a janela principal estar na tela (antes, o pedido
            // se perde). Pedir de novo uma janela aberta não muda nada.
            for _ in 0..<3 {
                try? await Task.sleep(for: .seconds(1.5))
                if Demo.settingsTab != nil { openSettings() }
                if Demo.opensShortcuts { openWindow(id: "shortcuts") }
            }
        }
        .overlay {
            if glowState.policy.enabled {
                EDRGlow(state: glowState)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.dataIsNewer {
            NewerDataView()
                .column(minWidth: Columns.content)
        } else {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.selection ?? .home {
        case .home:
            home
        case let .session(id):
            if model.shown(id) != nil {
                SessionView(sessionID: id)
                    .id(id)
            } else {
                home
            }
        case .profiles:
            ProfilesView()
                .column(minWidth: Columns.content)
        case .exports:
            ExportsView()
                .column(minWidth: Columns.content)
        }
    }

    private var home: some View {
        HomeView()
            .column(minWidth: Columns.content)
    }
}

extension View {
    /// Os avisos do app nesta janela.
    /// - Parameter review: na revisão deste evento, só as perguntas feitas nela (nil = os outros, na janela principal).
    func appAlert(_ model: AppModel, review: UUID? = nil) -> some View {
        let shown = model.alert.flatMap { $0.review == review ? $0 : nil }
        return alert(shown?.title ?? "", isPresented: Binding(get: { shown != nil }, set: { if !$0 { model.alert = nil } }), presenting: shown) { alert in
            AlertButtons(alert: alert)
        } message: { alert in
            Text(alert.message)
        }
    }
}

/// Os botões de um aviso (só "OK", se ele não pede uma escolha).
private struct AlertButtons: View {
    let alert: AppAlert

    var body: some View {
        if alert.buttons.isEmpty {
            Button("OK") {}
        } else {
            ForEach(alert.buttons) { button in
                Button(button.title, role: role(of: button), action: button.action)
                    .keyboardShortcut(button.role == .main ? .defaultAction : nil)
            }
        }
    }

    private func role(of button: AppAlert.Button) -> ButtonRole? {
        switch button.role {
        case .normal, .main: return nil
        case .cancel: return .cancel
        case .destructive: return .destructive
        }
    }
}

/// Os dados foram abertos por uma versão mais nova: esta não mexe em nada.
private struct NewerDataView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Atualize o app para continuar", systemImage: "arrow.down.app")
        } description: {
            Text("Os seus eventos e perfis já foram abertos por uma versão mais nova do \(AppInfo.displayName). Para não estragar nada, esta versão não abre nem grava esses dados.")
        } actions: {
            Button("Verificar Atualizações…") {
                Task { await model.updater.check(userInitiated: true) }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .navigationTitle(AppInfo.displayName)
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    let searchText: String

    private var filteredSessions: [ImportSession] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.shown }
        return model.shown.filter { $0.eventName.localizedStandardContains(query) }
    }

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            if searchText.isEmpty {
                Section {
                    Label("Início", systemImage: "house")
                        .badge(model.cards.count)
                        .tag(SidebarItem.home)
                    Label("Perfis", systemImage: "slider.horizontal.3")
                        .tag(SidebarItem.profiles)
                    Label("Exportações", systemImage: "square.and.arrow.up.on.square")
                        .badge(model.exports.stage == .ready ? model.exports.groups.count : 0)
                        .help("Acha as fotos que foram exportadas mais de uma vez")
                        .tag(SidebarItem.exports)
                }
            }

            Section("Eventos") {
                ForEach(filteredSessions) { session in
                    SessionRow(session: session, progress: model.jobs[session.id])
                        .tag(SidebarItem.session(session.id))
                        .contextMenu {
                            Button("Abrir no Lightroom", systemImage: "arrow.up.forward.app") { model.openInLightroom(session) }
                                .disabled(session.status != .ready)
                            Button("Mostrar no Finder", systemImage: "folder") { Finder.reveal(session.folderURL) }
                            if model.isBusy(session.id) {
                                Button("Pausar", systemImage: "pause") { model.pause(session.id) }
                            } else if session.canContinue {
                                Button("Continuar", systemImage: "play") { model.resume(session.id) }
                            }
                            Divider()
                            Button("Remover da Lista", systemImage: "minus.circle") { model.forgetSession(session.id) }
                                .disabled(model.isBusy(session.id))
                        }
                }
                if filteredSessions.isEmpty {
                    Text(searchText.isEmpty ? "Nenhum evento ainda" : "Nenhum evento encontrado")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let learning = model.learning {
                LearningStatus(state: learning)
            }
        }
    }
}

private struct SessionRow: View {
    let session: ImportSession
    let progress: JobProgress?

    var body: some View {
        Label {
            Text(name)
                .lineLimit(1)
        } icon: {
            Image(systemName: symbol)
        }
        .badge(badge)
        .help(help)
        .accessibilityLabel(name + ", " + help)
    }

    private var name: String { session.eventName.isEmpty ? tr("Sem nome") : session.eventName }

    private var isRunning: Bool { progress?.isRunning == true }

    private var symbol: String {
        if isRunning { return "arrow.down.circle" }
        if session.isConcluded { return "checkmark.seal" }
        switch session.status {
        case .failed: return "exclamationmark.triangle"
        case .paused: return "pause.circle"
        default: return "photo.on.rectangle"
        }
    }

    private var badge: Text? {
        if let progress, progress.isRunning {
            return Text(Format.percent(progress.fraction))
        }
        return session.summary.photos == 0 ? nil : Text(Format.number(session.summary.photos))
    }

    private var help: String {
        if let progress, progress.isRunning { return progress.title }
        return "\(Format.day(session.eventDate)) · \(SessionStatusText.detail(session))"
    }
}

/// Uma linha sobre o evento, igual na barra lateral e no Início.
enum SessionStatusText {
    static func detail(_ session: ImportSession) -> String {
        switch session.status {
        case .paused: return tr("Pausado, \(left(session))")
        case .failed: return tr("Parou no meio, \(left(session))")
        default:
            if session.isConcluded { return tr("Concluído · \(Format.kept(session.summary.kept))") }
            return "\(Format.kept(session.summary.kept)) · \(Format.rejected(session.summary.rejected))"
        }
    }

    private static func left(_ session: ImportSession) -> String {
        let waiting = session.summary.waiting
        if waiting == 0 { return tr("falta terminar") }
        return waiting == 1 ? tr("falta 1 foto") : tr("faltam \(Format.photos(waiting))")
    }
}

/// Progresso do aprendizado, no rodapé da barra lateral.
private struct LearningStatus: View {
    let state: LearningState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Aprendendo com suas edições", systemImage: "sparkles")
                .font(.subheadline.weight(.medium))
            ProgressView(value: state.total > 0 ? Double(state.completed) / Double(state.total) : 0)
                .controlSize(.small)
            Text(state.total > 0 ? "\(Format.number(state.completed)) de \(Format.photos(state.total))" : "Procurando fotos…")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Treino ou aprendizado em segundo plano, visível em qualquer tela.
/// Clicar leva aos perfis, onde está o detalhe.
struct BackgroundWorkHUD: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.selection = .profiles
        } label: {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 12) {
                    Image(systemName: model.training != nil ? "brain" : "photo.stack")
                        .font(.title3)
                        .symbolEffect(.pulse)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.headline)
                        Text(detail(now: context.date))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        ProgressView(value: fraction)
                            .frame(width: 220)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
        .help("Abrir os perfis")
    }

    private var profileName: String {
        let id = model.training?.profileID ?? model.learning?.profileID
        return id.flatMap { model.profile($0)?.name } ?? tr("perfil")
    }

    private var title: String {
        model.training != nil ? tr("Treinando \(profileName)") : tr("Lendo exemplos de \(profileName)")
    }

    private var fraction: Double {
        if let training = model.training { return training.fraction }
        if let learning = model.learning, learning.total > 0 { return Double(learning.completed) / Double(learning.total) }
        return 0
    }

    private func detail(now: Date) -> String {
        var parts: [String] = []
        if let training = model.training {
            parts.append(training.stage)
            parts.append(Format.percent(training.fraction))
            if let left = Remaining.estimate(fraction: training.fraction, startedAt: training.startedAt, now: now) { parts.append(left) }
        } else if let learning = model.learning {
            parts.append(learning.total > 0 ? tr("\(Format.number(learning.completed)) de \(Format.photos(learning.total))") : tr("Procurando fotos"))
            if let left = Remaining.estimate(fraction: fraction, startedAt: learning.startedAt, now: now) { parts.append(left) }
        }
        return parts.joined(separator: " · ")
    }
}
