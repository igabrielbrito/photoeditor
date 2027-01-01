import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// O que está aberto na tela do evento: o filtro, as fotos escolhidas, o
/// painel e as folhas. A tela, o botão "…" e o menu Evento mexem aqui.
@MainActor @Observable
final class EventScreen {
    enum Sheet: Identifiable {
        case report
        case redo(Redo)
        /// "Usar no Perfil…"
        case lesson
        /// "Acertar Relógios…"
        case clocks
        /// "Prévia…"
        case picks
        case conclude
        /// "Criar Perfil a Partir do Evento…"
        case profile
        /// "O que Falta…"
        case coverage
        /// Todas as fotos de uma parte, para pôr ou tirar.
        case part(SelectionBoard.Section)

        var id: String {
            switch self {
            case .report: return "report"
            case .redo: return "redo"
            case .lesson: return "lesson"
            case .clocks: return "clocks"
            case .picks: return "picks"
            case .conclude: return "conclude"
            case .profile: return "profile"
            case .coverage: return "coverage"
            case let .part(section): return "part-\(section.id.rawValue)"
            }
        }
    }

    let sessionID: UUID
    var filter = EventFilter()
    var selection = GridSelection()
    /// Onde a grade está (a linha do tempo anda com ela).
    @ObservationIgnored let scroll = GridScroll()
    /// As fotos que o filtro mostra, na ordem da grade (`SessionView` mantém em dia).
    @ObservationIgnored var order: [String] = []
    /// A seleção por partes ocupa o lugar da grade. nil = quem decide é o
    /// evento: ela aparece até você mandar editar.
    var showsBoard: Bool?
    var panel: EventPanel.Part = .photo
    var sheet: Sheet?
    /// Pergunta se reabre o Lightroom (ele ainda não leu os ajustes novos).
    var confirmsReopen = false

    init(sessionID: UUID) {
        self.sessionID = sessionID
    }

    func isOnBoard(_ session: ImportSession) -> Bool {
        session.choosesFirst == true && !session.isConcluded && session.summary.decided > 0 && (showsBoard ?? session.isChoosing)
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
        if let session, session.choosesFirst == true {
            let isOnBoard = screen?.isOnBoard(session) == true
            Button(isOnBoard ? "Ver como Grade" : "Editar Seleção", systemImage: isOnBoard ? "square.grid.3x3" : "rectangle.3.group") { screen?.showsBoard = !isOnBoard }
                .disabled(!isReady || session.isConcluded)
                .help("Pôr e tirar fotos, parte por parte do evento")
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
        Button("Criar Perfil a Partir do Evento…", systemImage: "person.crop.rectangle.badge.plus") { screen?.sheet = .profile }
            .disabled(session.map { !model.canCreateProfile(from: $0.id) } ?? true)
            .help("Um perfil novo, com o que este sabe e com o que você editou neste evento")
        Divider()
        Button("Relatório…", systemImage: "chart.bar.doc.horizontal") { screen?.sheet = .report }
            .disabled((session?.summary.decided ?? 0) == 0)
            .help("Quanto foi aproveitado, de quem, e o que aconteceu com as fotos")
        if let session, session.kind != nil {
            Button("O que Falta…", systemImage: "checklist") { screen?.sheet = .coverage }
                .disabled(session.summary.decided == 0)
                .help("O que este tipo de evento precisa ter, e o recado para o fotógrafo")
        }
        Button("Prévia…", systemImage: "star") { screen?.sheet = .picks }
            .disabled(!isReady || (session?.summary.kept ?? 0) == 0)
            .help("Separa as melhores fotos, uma de cada momento, e marca como destaque")
        if (session?.summary.cameras.count ?? 0) > 1 {
            Button("Acertar Relógios…", systemImage: "clock.arrow.2.circlepath") { screen?.sheet = .clocks }
                .disabled(!isReady)
                .help("Põe as fotos de todas as câmeras na mesma hora")
        }
        Divider()
        conclusion
        Divider()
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
            Button("Conferir Exportações", systemImage: "square.and.arrow.up.on.square") { model.checkExports(in: URL(fileURLWithPath: export, isDirectory: true)) }
                .help("Acha as fotos que foram exportadas mais de uma vez")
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
    private var conclusion: some View {
        if let session, session.isConcluded {
            Button("Editar o Evento", systemImage: "pencil") { model.reopen(session.id) }
        } else {
            Button(session?.isReopened == true ? "Concluir de Novo…" : "Concluir…", systemImage: "checkmark.seal") { screen?.sheet = .conclude }
                .disabled(!isReady || session.map { !model.canConclude($0.id) } ?? true)
        }
        if let session { VersionItems(model: model, session: session) }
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
        case .plan: return tr("Só a seleção e a edição")
        case .analysis: return tr("Tudo, desde a análise")
        }
    }

    var detail: String {
        switch self {
        case .plan: return tr("Usa a análise que já existe, com o perfil como está agora. É rápido.")
        case .analysis: return tr("Lê cada foto outra vez (foco, rostos, luz e cena). Leva o mesmo tempo da primeira vez.")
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
        VStack(spacing: 0) {
            Text(session.eventName.isEmpty ? "Refazer o Evento" : "Refazer \(session.eventName)")
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 24)
                .padding(.horizontal, 28)
            options
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Refazer", action: run)
                    .keyboardShortcut(.defaultAction)
            }
            .sheetFooter()
        }
        .frame(width: 460)
    }

    private var options: some View {
        let edited = model.editedCount(session.id)
        return Form {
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
                             : (edited == 1 ? "Ela fica como está." : "Elas ficam como estão."))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func run() {
        dismiss()
        switch redo {
        case .plan: model.reprocess(session.id, replacingEdits: replacesEdits)
        case .analysis: model.reanalyze(session.id, all: true, replacingEdits: replacesEdits)
        }
    }
}
