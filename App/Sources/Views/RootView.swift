import PhotoEditorCore
import SwiftUI

/// Janela principal: barra lateral de vidro (macOS 26) + conteúdo.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @EnvironmentObject private var preferences: Preferences
    @State private var searchText = ""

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
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            detail
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Buscar eventos")
        .sheet(item: $model.importRequest) { request in
            ImportSheet(request: request)
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .sheet(isPresented: Bindable(model.updater).isPresented) {
            UpdateSheet()
        }
        .onChange(of: model.isWorking) { wasWorking, working in
            if wasWorking && !working { model.settleWorkGlow() }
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
        switch model.selection ?? .home {
        case .home:
            HomeView()
        case let .session(id):
            if model.session(id) != nil {
                SessionView(sessionID: id)
                    .id(id)
            } else {
                HomeView()
            }
        case .profiles:
            ProfilesView()
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    let searchText: String

    private var filteredSessions: [ImportSession] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.sessions }
        return model.sessions.filter { $0.eventName.localizedStandardContains(query) }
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
                            Divider()
                            Button("Remover da Lista", systemImage: "minus.circle", role: .destructive) { model.forgetSession(session.id) }
                                .disabled(model.jobs[session.id]?.isRunning == true)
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
            Text(session.eventName.isEmpty ? "Sem nome" : session.eventName)
                .lineLimit(1)
        } icon: {
            Image(systemName: symbol)
        }
        .badge(badge)
        .help(help)
    }

    private var isRunning: Bool { progress?.isRunning == true }

    private var symbol: String {
        if isRunning { return "arrow.down.circle" }
        if session.status == .failed { return "exclamationmark.triangle" }
        return "photo.on.rectangle"
    }

    private var badge: Text? {
        if let progress, progress.isRunning {
            return Text("\(Int((progress.fraction * 100).rounded()))%")
        }
        return session.photos.isEmpty ? nil : Text("\(session.photos.count)")
    }

    private var help: String {
        if let progress, progress.isRunning { return progress.title }
        if session.status == .failed { return "Importação interrompida" }
        return "\(Format.day(session.eventDate)) · \(session.keptCount) mantidas · \(session.rejectedCount) rejeitadas"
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
            Text(state.total > 0 ? "\(state.completed) de \(state.total) fotos" : "Procurando fotos…")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
