import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// O que está aberto na tela do evento: o filtro, as fotos escolhidas, o
/// painel e as folhas. A tela, o botão "…" e o menu Evento mexem aqui.
@MainActor @Observable
final class EventScreen {
    enum Sheet: Identifiable {
        case summary
        case redo(Redo)
        /// "Usar no Perfil…"
        case lesson

        var id: String {
            switch self {
            case .summary: return "summary"
            case .redo: return "redo"
            case .lesson: return "lesson"
            }
        }
    }

    let sessionID: UUID
    var filter = EventFilter()
    var selection = GridSelection()
    /// As fotos que o filtro mostra, na ordem da grade (`SessionView` mantém em dia).
    @ObservationIgnored var order: [String] = []
    var panel: EventPanel.Part = .photo
    var sheet: Sheet?
    /// Pergunta se reabre o Lightroom (ele ainda não leu os ajustes novos).
    var confirmsReopen = false

    init(sessionID: UUID) {
        self.sessionID = sessionID
    }

    #if DEMO
    /// A tela à vista, para o teste de velocidade.
    static weak var current: EventScreen?
    #endif

    /// Mostra uma parte do painel (e esconde, se ela já estava à vista).
    func toggle(_ part: EventPanel.Part) {
        let shown = UserDefaults.standard.object(forKey: Self.panelKey) as? Bool ?? true
        UserDefaults.standard.set(!(shown && panel == part), forKey: Self.panelKey)
        panel = part
    }

    func show(_ part: EventPanel.Part) {
        panel = part
        UserDefaults.standard.set(true, forKey: Self.panelKey)
    }

    static let panelKey = "showInspector"
}

extension FocusedValues {
    /// A tela do evento na janela da frente.
    @Entry var eventScreen: EventScreen?
}

/// As ações do evento, iguais no botão "…" e no menu Evento.
struct EventMenuItems: View {
    /// O menu da barra de menus tem tudo; o botão "…" não repete o que já é botão.
    var isMenuBar = false
    let model: AppModel
    let screen: EventScreen?
    @Environment(\.openWindow) private var openWindow

    private var session: ImportSession? { screen.flatMap { model.shown($0.sessionID) } }
    private var isBusy: Bool { session.map { model.isBusy($0.id) } ?? false }
    private var isReady: Bool { session?.status == .ready && !isBusy }

    var body: some View {
        if isMenuBar {
            Button("Revisar as que Faltam", systemImage: "rectangle.stack") { review(.remaining) }
                .keyboardShortcut("r")
                .disabled((session?.summary.toReview ?? 0) == 0)
        }
        Button("Revisar Todas as Fotos", systemImage: "rectangle.stack") { review(.all) }
            .disabled((session?.summary.decided ?? 0) == 0)
        if isMenuBar {
            Button("Abrir no Lightroom", systemImage: "arrow.up.forward.app") { screen?.openInLightroom(model) }
                .keyboardShortcut("l")
                .disabled(!isReady || model.reopeningLightroom != nil || model.openingLightroom != nil)
        }
        if model.lightroomRunning, let session, session.openedInLightroomAt != nil {
            Button("Reabrir o Lightroom", systemImage: "arrow.triangle.2.circlepath") { model.reopenLightroom(session.id) }
                .disabled(isBusy || model.reopeningLightroom != nil)
        }
        Divider()
        if isMenuBar {
            Button("Ajustar Seleção", systemImage: "slider.horizontal.3") { screen?.show(.selection) }
                .disabled(!isReady)
            Button("Ajustar Edição", systemImage: "wand.and.stars") { screen?.show(.editing) }
                .disabled(!isReady)
        }
        Button("Refazer o Evento…", systemImage: "arrow.clockwise") { screen?.sheet = .redo(.plan) }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(!isReady || session.map { model.replanning.contains($0.id) } ?? true)
        Button("Aprender com as Correções no Lightroom", systemImage: "sparkles") {
            if let session { model.learn(fromSession: session.id) }
        }
        .disabled(!isReady || model.learning != nil)
        Button("Usar no Perfil…", systemImage: "checkmark.rectangle.stack") { screen?.sheet = .lesson }
            .disabled(!isReady || model.learning != nil)
            .help("Passa para os próximos eventos o que você ensinou neste")
        Divider()
        Button("Resumo do Evento", systemImage: "chart.bar.doc.horizontal") { screen?.sheet = .summary }
            .disabled(session == nil)
        Button("Mostrar no Finder", systemImage: "folder") {
            if let session { Finder.reveal(session.folderURL) }
        }
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .disabled(session == nil)
        Button("Copiar Caminho da Pasta", systemImage: "document.on.document") {
            if let session { Finder.copyPath(session.folderURL) }
        }
        .disabled(session == nil)
        if let export = session?.exportFolderPath {
            Button("Abrir Pasta de Exportação", systemImage: "square.and.arrow.up") { Finder.open(URL(fileURLWithPath: export)) }
        }
        if let session { cloud(session) }
        Divider()
        if let session, isBusy {
            Button("Pausar", systemImage: "pause") { model.pause(session.id) }
        } else if let session, session.canContinue {
            Button("Continuar", systemImage: "play") { model.resume(session.id) }
        }
        Button("Remover da Lista", systemImage: "minus.circle") {
            if let session { model.forgetSession(session.id) }
        }
        .disabled(session == nil || isBusy)
        .help("As fotos e os ajustes continuam na pasta. Dá para desfazer com ⌘Z.")
    }

    @ViewBuilder
    private func cloud(_ session: ImportSession) -> some View {
        if model.cloudOnly[session.id] != nil {
            if session.keepDownloaded == true {
                Button("Deixar o macOS Tirar do Mac", systemImage: "icloud") { model.allowRemoval(session.id) }
                    .help("As fotos podem ficar só no iCloud quando faltar espaço (use quando terminar de editar)")
            } else {
                Button("Manter Fotos neste Mac", systemImage: "icloud.and.arrow.down") { model.keepDownloaded(session.id) }
                    .help("Baixa as fotos que estão só no iCloud e não deixa o macOS tirá-las do Mac")
            }
        }
    }

    private func review(_ scope: ReviewScope) {
        guard let screen else { return }
        model.requestReview(screen.sessionID, scope: scope, startID: scope == .all ? screen.selection.current : nil)
        openWindow(id: "review", value: screen.sessionID)
    }
}

extension EventScreen {
    /// Abre o Lightroom no evento (e pergunta se reabre, quando ele ainda não leu os ajustes novos).
    func openInLightroom(_ model: AppModel) {
        guard let session = model.session(sessionID) else { return }
        if model.lightroomNeedsReopen(session) { confirmsReopen = true } else { model.openInLightroom(session) }
    }
}

// MARK: - Refazer

/// O que refazer no evento.
enum Redo: CaseIterable, Identifiable {
    /// A seleção e a edição, com a análise que já existe.
    case plan
    /// Tudo, desde a análise.
    case analysis

    var id: Self { self }

    var title: String {
        switch self {
        case .plan: return "Só a seleção e a edição"
        case .analysis: return "Tudo, desde a análise"
        }
    }

    var detail: String {
        switch self {
        case .plan: return "Usa a análise que já existe, com o perfil como está agora. É rápido."
        case .analysis: return "Lê cada foto outra vez (foco, rostos, luz e cena). Leva o mesmo tempo da primeira vez."
        }
    }
}

/// "Refazer": um lugar só, que diz o que muda, quanto demora e o que fazer com
/// as fotos que você editou no Lightroom.
struct RedoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession
    @State private var redo: Redo
    @State private var replacesEdits = false

    init(session: ImportSession, redo: Redo) {
        self.session = session
        _redo = State(initialValue: redo)
    }

    var body: some View {
        let edited = model.editedCount(session.id)
        Form {
            Section {
                Picker("O que refazer", selection: $redo) {
                    ForEach(Redo.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                Text(redo.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } footer: {
                Text("O que você manteve ou rejeitou na revisão continua.")
            }
            if edited > 0 {
                Section {
                    Toggle(isOn: $replacesEdits) {
                        Text(edited == 1 ? "Atualizar também a foto que você editou no Lightroom" : "Atualizar também as \(Format.photos(edited)) que você editou no Lightroom")
                        Text(replacesEdits
                             ? "As suas edições ficam guardadas aqui e voltam com ⌘Z."
                             : "\(edited == 1 ? "Ela fica" : "Elas ficam") como \(edited == 1 ? "está" : "estão").")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 460)
        .navigationTitle("Refazer \(session.eventName.isEmpty ? "o evento" : session.eventName)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Refazer", action: run)
            }
        }
    }

    private func run() {
        dismiss()
        switch redo {
        case .plan: model.reprocess(session.id, replacingEdits: replacesEdits)
        case .analysis: model.reanalyze(session.id, all: true, replacingEdits: replacesEdits)
        }
    }
}
