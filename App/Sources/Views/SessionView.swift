import PhotoEditorCore
import PhotoEditorModel
import SwiftUI
import TipKit

enum VerdictFilter: Hashable {
    case all
    case kept
    case rejected
}

/// Filtros da pré-edição.
enum EditFilter: Hashable, CaseIterable {
    case suggestions
    case review
    case monochrome

    var label: String {
        switch self {
        case .suggestions: return "Com outra versão para testar"
        case .review: return "Para revisar a edição"
        case .monochrome: return "Em preto e branco"
        }
    }

    var symbol: String {
        switch self {
        case .suggestions: return "rectangle.2.swap"
        case .review: return "exclamationmark.bubble"
        case .monochrome: return "circle.lefthalf.filled"
        }
    }

    func count(in summary: EventSummary) -> Int {
        switch self {
        case .suggestions: return summary.withSuggestions
        case .review: return summary.editToCheck
        case .monochrome: return summary.monochrome
        }
    }

    func matches(_ photo: SessionPhoto) -> Bool {
        guard let plan = photo.plan else { return false }
        switch self {
        case .suggestions: return plan.hasSuggestions
        case .review: return plan.needsReview == true
        case .monochrome: return plan.isMonochrome
        }
    }
}

/// Revisão de um evento: grade de fotos (conteúdo, sem vidro), barra de
/// ferramentas de vidro com filtros e a ação principal, e um painel de
/// progresso flutuante enquanto a importação roda.
///
/// Atalhos iguais aos do Lightroom: P mantém, X rejeita, U volta à decisão do
/// app, Espaço abre a foto grande.
struct SessionView: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID

    @State private var filter: VerdictFilter = .all
    @State private var reason: CullReason?
    @State private var editFilter: EditFilter?
    @State private var selectedID: String?
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage(ThumbnailZoom.key) private var cellSize: Double = ThumbnailZoom.defaultSize
    @State private var pinchBase: Double?
    @State private var onlyUnreviewed = false
    @Environment(\.openWindow) private var openWindow
    @State private var showingSummary = false
    @State private var showingTuner = false
    @State private var showingEditTuner = false
    @State private var confirmingReopen = false
    /// O que refazer, se você editou fotos do evento no Lightroom (pergunta antes).
    @State private var redoing: Redo?
    @State private var columns = 4
    @FocusState private var gridFocused: Bool

    private let lightroomTip = LightroomTip()
    private let keysTip = ReviewKeysTip()

    private var session: ImportSession? { model.session(sessionID) }
    private var progress: JobProgress? { model.jobs[sessionID] }

    private var visiblePhotos: [SessionPhoto] {
        guard let session else { return [] }
        return session.photos.filter { photo in
            guard photo.analysis != nil else { return false }
            switch filter {
            case .all: break
            case .kept: if photo.verdict != .keep { return false }
            case .rejected: if photo.verdict != .reject { return false }
            }
            if let reason, !(photo.effectiveDecision?.allReasons.contains(reason) ?? false) { return false }
            if let editFilter, !editFilter.matches(photo) { return false }
            if onlyUnreviewed, photo.override != nil { return false }
            return true
        }
    }

    /// Durante a importação (e logo depois), a tela de análise ocupa o conteúdo.
    private var showsStage: Bool {
        guard let progress else { return false }
        return progress.isRunning || progress.phase == .done
    }

    var body: some View {
        if let session {
            Group {
                if showsStage, let progress {
                    AnalysisStage(
                        eventName: session.eventName.isEmpty ? "Sem nome" : session.eventName,
                        progress: progress,
                        live: model.live[sessionID] ?? LiveAnalysis(),
                        onPause: { model.pause(sessionID) },
                        onReview: { withAnimation(.smooth(duration: 0.5)) { model.dismissJob(sessionID) } },
                        onOpenLightroom: session.status == .ready ? { model.openInLightroom(session) } : nil
                    )
                    .transition(.opacity)
                } else {
                    content(session)
                        .overlay(alignment: .bottom) {
                            if case let .failed(reason)? = progress?.phase {
                                FailureHUD(sessionID: sessionID, reason: reason)
                                    .padding(.horizontal, 20)
                                    .padding(.bottom, 22)
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .transition(.opacity)
                }
            }
                .animation(.smooth(duration: 0.5), value: showsStage)
                .animation(.smooth, value: progress?.phase)
                .navigationTitle(session.eventName.isEmpty ? "Sem nome" : session.eventName)
                .navigationSubtitle(subtitle(session))
                .toolbar { toolbar(session) }
                .inspector(isPresented: Binding(get: { showInspector && !showsStage }, set: { showInspector = $0 })) {
                    inspector(session)
                        .inspectorColumnWidth(min: 270, ideal: 310, max: 400)
                }
                .sheet(isPresented: $showingSummary) {
                    SessionSummarySheet(session: session)
                }
                .redoDialog($redoing, edited: model.editedCount(sessionID)) { redo, replacing in
                    run(redo, replacingEdits: replacing)
                }
                .task(id: sessionID) {
                    // Notas que você deu no Lightroom e fotos que estão só no iCloud.
                    model.refreshSession(sessionID)
                }
                .onAppear {
                    if Demo.opensEditing {
                        Demo.opensEditing = false
                        showingEditTuner = true
                    }
                    if Demo.opensSelection {
                        Demo.opensSelection = false
                        showingTuner = true
                    }
                    if Demo.opensReview {
                        Demo.opensReview = false
                        openReview(.all, start: visiblePhotos.dropFirst(14).first?.id)
                    }
                    if Demo.opensPreview {
                        Demo.opensPreview = false
                        selectedID = visiblePhotos.dropFirst(5).first?.id
                        openReview(.all, start: selectedID)
                    }
                }
        }
    }

    /// Abre a revisão (janela própria) com as fotos do filtro, a partir de uma foto.
    private func openReview(_ scope: ReviewScope, start: String?) {
        model.requestReview(sessionID, scope: scope, startID: start)
        openWindow(id: "review", value: sessionID)
    }

    /// Refaz o evento. Com fotos editadas no Lightroom, pergunta antes o que fazer com elas.
    private func ask(_ redo: Redo) {
        if model.editedCount(sessionID) > 0 { redoing = redo } else { run(redo, replacingEdits: false) }
    }

    private func run(_ redo: Redo, replacingEdits: Bool) {
        switch redo {
        case .plan: model.reprocess(sessionID, replacingEdits: replacingEdits)
        case .analysis: model.reanalyze(sessionID, all: true, replacingEdits: replacingEdits)
        }
    }

    private func subtitle(_ session: ImportSession) -> String {
        let summary = session.summary
        var parts = [Format.shortDay(session.eventDate)]
        if summary.analyzed == 0 {
            if summary.photos > 0 { parts.append(Format.photos(summary.photos)) }
        } else if summary.toReview == 0 {
            parts.append(summary.analyzed == 1 ? "1 foto revisada" : "todas as \(Format.photos(summary.analyzed)) revisadas")
        } else {
            parts.append("\(Format.number(summary.reviewed)) de \(Format.number(summary.analyzed)) revisadas")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Conteúdo

    @ViewBuilder
    private func content(_ session: ImportSession) -> some View {
        if !session.isLoaded {
            ProgressView("Abrindo o evento…")
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if session.summary.analyzed == 0 {
            stopped(session)
        } else if visiblePhotos.isEmpty {
            VStack(spacing: 0) {
                EventNotices(session: session)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                ContentUnavailableView {
                    Label("Nenhuma foto", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Nenhuma foto corresponde a este filtro.")
                } actions: {
                    Button("Mostrar Todas") {
                        filter = .all
                        reason = nil
                        editFilter = nil
                        onlyUnreviewed = false
                    }
                }
            }
        } else {
            grid(session)
        }
    }

    /// Nenhuma foto analisada ainda: diz por quê e o que fazer.
    private func stopped(_ session: ImportSession) -> some View {
        let summary = session.summary
        return ContentUnavailableView {
            Label(session.status == .failed ? "A importação parou" : (summary.waiting > 0 ? "Importação pausada" : "Sem fotos analisadas"), systemImage: summary.waiting > 0 ? "pause.circle" : "photo.on.rectangle")
        } description: {
            if summary.waiting > 0 {
                Text("\(Format.photos(summary.waiting)) já \(summary.waiting == 1 ? "está" : "estão") no Mac, esperando a análise. Dá para continuar de onde parou.")
            } else if summary.failed > 0 {
                Text("\(Format.photos(summary.failed)) não \(summary.failed == 1 ? "abriu" : "abriram") na análise. \(session.photos.compactMap(\.error).first.map { "Motivo: \($0)" } ?? "")")
            } else {
                Text("A pasta deste evento não tem fotos RAW.")
            }
        } actions: {
            if summary.waiting > 0 || session.status == .paused {
                Button("Continuar") { model.resume(session.id) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            } else if summary.failed > 0 {
                Button("Tentar de Novo") { model.retryFailed(session.id) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
            Button("Mostrar no Finder") { Finder.reveal(session.folderURL) }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
    }

    private func grid(_ session: ImportSession) -> some View {
        let photos = visiblePhotos
        let thumbnails = model.place.thumbnails(for: session.id)
        return GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        EventNotices(session: session)
                        TipView(keysTip)
                            .tipBackground(.fill.quinary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: 18) {
                            ForEach(photos) { photo in
                                PhotoCell(
                                    photo: photo,
                                    thumbnail: thumbnails.appendingPathComponent(photo.id + ".jpg"),
                                    isSelected: photo.id == selectedID
                                )
                                .id(photo.id)
                                .onTapGesture(count: 2) {
                                    selectedID = photo.id
                                    openReview(scopeForFilter, start: photo.id)
                                }
                                .onTapGesture {
                                    selectedID = photo.id
                                    gridFocused = true
                                }
                                .contextMenu { contextMenu(for: photo, in: session) }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, progress != nil ? 110 : 24)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($gridFocused)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            let base = pinchBase ?? cellSize
                            pinchBase = base
                            cellSize = ThumbnailZoom.clamp(base * value.magnification)
                        }
                        .onEnded { _ in pinchBase = nil }
                )
                .onKeyPress(.leftArrow) { move(-1, in: photos, proxy: proxy) }
                .onKeyPress(.rightArrow) { move(1, in: photos, proxy: proxy) }
                .onKeyPress(.upArrow) { move(-columns, in: photos, proxy: proxy) }
                .onKeyPress(.downArrow) { move(columns, in: photos, proxy: proxy) }
                .onKeyPress(.space) {
                    guard selectedID != nil else { return .ignored }
                    openReview(scopeForFilter, start: selectedID)
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "pxuPXU")) { press in
                    handleVerdictKey(press.characters.lowercased(), photos: photos, proxy: proxy)
                }
                .onAppear {
                    columns = columnCount(for: geometry.size.width)
                    if selectedID == nil { selectedID = photos.first?.id }
                    gridFocused = true
                }
                .onChange(of: geometry.size.width) { columns = columnCount(for: geometry.size.width) }
                .onChange(of: cellSize) { columns = columnCount(for: geometry.size.width) }
            }
        }
    }

    /// A revisão aberta da grade mostra as mesmas fotos do filtro.
    private var scopeForFilter: ReviewScope {
        if onlyUnreviewed { return .remaining }
        switch filter {
        case .all: return .all
        case .kept: return .kept
        case .rejected: return .rejected
        }
    }

    private func columnCount(for width: Double) -> Int {
        max(1, Int((width - 40 + 14) / (cellSize + 14)))
    }

    private func move(_ offset: Int, in photos: [SessionPhoto], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !photos.isEmpty else { return .ignored }
        let current = photos.firstIndex(where: { $0.id == selectedID }) ?? -1
        let next = min(max(current + offset, 0), photos.count - 1)
        selectedID = photos[next].id
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(photos[next].id) }
        return .handled
    }

    private func handleVerdictKey(_ key: String, photos: [SessionPhoto], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard let selectedID, let photo = photos.first(where: { $0.id == selectedID }) else { return .ignored }
        switch key {
        case "p": model.setVerdict(.keep, for: [photo.id], in: sessionID)
        case "x": model.setVerdict(.reject, for: [photo.id], in: sessionID)
        case "u": model.setVerdict(nil, for: [photo.id], in: sessionID)
        default: return .ignored
        }
        keysTip.invalidate(reason: .actionPerformed)
        // Como no Lightroom: avança para a próxima foto depois de decidir.
        if key != "u" { _ = move(1, in: photos, proxy: proxy) }
        return .handled
    }

    @ViewBuilder
    private func contextMenu(for photo: SessionPhoto, in session: ImportSession) -> some View {
        Button("Manter", systemImage: "checkmark.circle") { model.setVerdict(.keep, for: [photo.id], in: sessionID) }
        Button("Rejeitar", systemImage: "xmark.circle") { model.setVerdict(.reject, for: [photo.id], in: sessionID) }
        if photo.override != nil {
            Button("Voltar à Decisão Automática", systemImage: "arrow.uturn.backward") {
                model.setVerdict(nil, for: [photo.id], in: sessionID)
            }
        }
        if let alternatives = photo.plan?.alternatives, !alternatives.isEmpty {
            Menu("Usar Outra Versão", systemImage: "rectangle.2.swap") {
                ForEach(alternatives) { alternative in
                    Button(alternative.reason.label) {
                        model.useAlternative(alternative.id, for: photo.id, in: sessionID)
                    }
                }
            }
        }
        Divider()
        Button("Ver em Tamanho Grande", systemImage: "arrow.up.left.and.arrow.down.right") {
            selectedID = photo.id
            openReview(scopeForFilter, start: photo.id)
        }
        Button("Mostrar no Finder", systemImage: "folder") { Finder.reveal(session.folderURL.appendingPathComponent(photo.id)) }
    }

    // MARK: - Inspetor

    @ViewBuilder
    private func inspector(_ session: ImportSession) -> some View {
        if let selectedID, let photo = session.photos.first(where: { $0.id == selectedID }) {
            PhotoInspector(session: session, photo: photo)
        } else {
            ContentUnavailableView("Nenhuma Foto Selecionada", systemImage: "photo", description: Text("Escolha uma foto para ver por que ela foi mantida ou rejeitada."))
        }
    }

    // MARK: - Barra de ferramentas

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Mostrar", selection: $filter) {
                Text("Todas").tag(VerdictFilter.all)
                Text("Mantidas").tag(VerdictFilter.kept)
                Text("Rejeitadas").tag(VerdictFilter.rejected)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(showsStage)
            .help("Mostrar todas, só as mantidas ou só as rejeitadas")
        }

        ToolbarItem {
            Menu {
                Toggle("Só as que Faltam Revisar (\(Format.number(session.summary.toReview)))", systemImage: "hand.raised.slash", isOn: $onlyUnreviewed)
                Divider()
                Picker("Motivo", selection: $reason) {
                    Label("Qualquer motivo", systemImage: "circle.dashed").tag(CullReason?.none)
                    Divider()
                    ForEach(CullReason.allCases, id: \.self) { reason in
                        Label("\(reason.pluralLabel) (\(Format.number(session.summary.count(of: reason))))", systemImage: reason.symbol)
                            .tag(Optional(reason))
                    }
                }
                .pickerStyle(.inline)
                Picker("Pré-edição", selection: $editFilter) {
                    Label("Qualquer edição", systemImage: "circle.dashed").tag(EditFilter?.none)
                    Divider()
                    ForEach(EditFilter.allCases, id: \.self) { item in
                        Label("\(item.label) (\(Format.number(item.count(in: session.summary))))", systemImage: item.symbol)
                            .tag(Optional(item))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Filtrar", systemImage: reason == nil && editFilter == nil && !onlyUnreviewed ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
            }
            .disabled(showsStage)
            .help(onlyUnreviewed ? "Mostrando: só as que faltam revisar" : (reason.map { "Mostrando: \($0.pluralLabel.lowercased())" } ?? editFilter.map { "Mostrando: \($0.label.lowercased())" } ?? "Filtrar por motivo, pela pré-edição ou pelo que falta revisar"))
        }

        ToolbarItem {
            Button {
                showingTuner = true
            } label: {
                Label("Ajustar Seleção", systemImage: session.cullingOverride == nil ? "slider.horizontal.3" : "slider.horizontal.below.square.filled.and.square")
            }
            .disabled(showsStage || session.status != .ready)
            .help("Mudar o rigor do foco e das outras regras e ver o resultado na hora")
            .popover(isPresented: $showingTuner, arrowEdge: .bottom) {
                SelectionTuner(sessionID: sessionID, initial: model.cullingSettings(for: session)) {
                    // Espera o painel fechar: a pergunta aparece na janela.
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        ask(.analysis)
                    }
                }
            }
        }

        ToolbarItem {
            Button {
                showingEditTuner = true
            } label: {
                Label("Ajustar Edição", systemImage: session.intensity == nil && session.cropping == nil ? "wand.and.stars" : "wand.and.stars.inverse")
            }
            .disabled(showsStage || session.status != .ready)
            .help("Trocar o perfil, a intensidade ou o recorte deste evento e ver o resultado")
            .popover(isPresented: $showingEditTuner, arrowEdge: .bottom) {
                EditTuner(sessionID: sessionID, initial: model.editChoice(for: session))
            }
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            lightroomButton(session)
        }

        // Um botão em destaque por vez: revisar; depois, abrir no Lightroom.
        if session.summary.toReview > 0 {
            ToolbarItem {
                Button {
                    openReview(.remaining, start: nil)
                } label: {
                    Label("Revisar \(Format.number(session.summary.toReview))", systemImage: "rectangle.stack")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.glassProminent)
                .disabled(showsStage || session.status != .ready)
                .help("Revisar uma a uma as fotos que faltam (→ mantém, ← rejeita)")
            }
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            Menu {
                Button("Mostrar no Finder", systemImage: "folder") { Finder.reveal(session.folderURL) }
                if let export = session.exportFolderPath {
                    Button("Abrir Pasta de Exportação", systemImage: "square.and.arrow.up") { Finder.open(URL(fileURLWithPath: export)) }
                }
                Divider()
                Button("Resumo do Evento", systemImage: "chart.bar.doc.horizontal") { showingSummary = true }
                Button("Revisar Todas as Fotos", systemImage: "rectangle.stack") { openReview(.all, start: selectedID) }
                    .disabled(session.status != .ready || showsStage)
                Divider()
                if session.summary.waiting > 0 && !model.isBusy(session.id) {
                    Button("Continuar Importação (\(Format.number(session.summary.waiting)))", systemImage: "play.circle") { model.resume(session.id) }
                }
                Button("Refazer com o Perfil Atual…", systemImage: "arrow.clockwise") { ask(.plan) }
                    .disabled(!canRedo(session) || model.replanning.contains(session.id))
                    .help("Refaz a seleção e a edição com a análise que já existe. O que você decidiu continua.")
                Button("Analisar Tudo de Novo…", systemImage: "sparkles.rectangle.stack") { ask(.analysis) }
                    .disabled(!canRedo(session))
                    .help("Lê todas as fotos outra vez e refaz a seleção e a edição. O que você decidiu continua.")
                Button("Aprender com as Correções no Lightroom", systemImage: "sparkles") { model.learn(fromSession: session.id) }
                    .disabled(!canRedo(session) || model.learning != nil)
                if model.lightroomRunning, session.openedInLightroomAt != nil {
                    Button("Reabrir o Lightroom", systemImage: "arrow.triangle.2.circlepath") { model.reopenLightroom(session.id) }
                        .disabled(model.reopeningLightroom != nil)
                }
                if model.cloudOnly[session.id] != nil {
                    Divider()
                    if session.keepDownloaded == true {
                        Button("Deixar o macOS Tirar do Mac", systemImage: "icloud") { model.allowRemoval(session.id) }
                            .help("As fotos podem ficar só no iCloud quando faltar espaço (use quando terminar de editar)")
                    } else {
                        Button("Manter Fotos neste Mac", systemImage: "icloud.and.arrow.down") { model.keepDownloaded(session.id) }
                            .help("Baixa as fotos que estão só no iCloud e não deixa o macOS tirá-las do Mac")
                    }
                }
                Divider()
                Button("Remover da Lista", systemImage: "minus.circle") { model.forgetSession(session.id) }
                    .disabled(model.isBusy(session.id))
                    .help("As fotos e os ajustes continuam na pasta. Dá para desfazer com ⌘Z.")
            } label: {
                Label("Mais", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
        }

        ToolbarItem {
            Button {
                withAnimation { showInspector.toggle() }
            } label: {
                Label("Inspetor", systemImage: "sidebar.right")
            }
            .help(showInspector ? "Ocultar inspetor" : "Mostrar inspetor")
        }
    }

    private func canRedo(_ session: ImportSession) -> Bool {
        session.status == .ready && !model.isBusy(session.id)
    }

    @ViewBuilder
    private func lightroomButton(_ session: ImportSession) -> some View {
        let button = Button {
            lightroomTip.invalidate(reason: .actionPerformed)
            if model.lightroomNeedsReopen(session) {
                confirmingReopen = true
            } else {
                model.openInLightroom(session)
            }
        } label: {
            Label("Abrir no Lightroom", systemImage: "arrow.up.forward.app")
                .labelStyle(.titleAndIcon)
        }
        .disabled(session.status != .ready || model.isBusy(session.id) || model.reopeningLightroom != nil || model.openingLightroom != nil)
        .popoverTip(lightroomTip)
        .help("Abre o Lightroom e mostra a pasta do evento. O caminho da pasta fica copiado, no lugar do que você tinha copiado antes.")
        .confirmationDialog("Reabrir o Lightroom?", isPresented: $confirmingReopen) {
            Button("Reabrir o Lightroom") { model.reopenLightroom(sessionID) }
            Button("Só Mostrar o Lightroom") { model.openInLightroom(session) }
        } message: {
            Text("O Lightroom ainda mostra os ajustes anteriores: ele só lê o que mudou aqui quando é aberto de novo. Reabrir fecha o Lightroom (como o ⌘Q) e abre de novo neste evento.")
        }
        if session.summary.toReview == 0 {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}

// MARK: - Refazer

/// O que refazer no evento.
enum Redo: Identifiable {
    /// A seleção e a edição, com a análise que já existe.
    case plan
    /// Tudo, desde a análise.
    case analysis

    var id: Self { self }

    var title: String {
        switch self {
        case .plan: return "Refazer com o perfil atual"
        case .analysis: return "Analisar tudo de novo"
        }
    }
}

extension View {
    /// "Atualizar também as fotos que você editou no Lightroom?"
    func redoDialog(_ redo: Binding<Redo?>, edited: Int, perform: @escaping (Redo, _ replacingEdits: Bool) -> Void) -> some View {
        alert(redo.wrappedValue?.title ?? "", isPresented: Binding(get: { redo.wrappedValue != nil }, set: { if !$0 { redo.wrappedValue = nil } }), presenting: redo.wrappedValue) { item in
            Button("Manter as Minhas Edições") { perform(item, false) }
                .keyboardShortcut(.defaultAction)
            Button("Atualizar Também") { perform(item, true) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text(edited == 1
                 ? "Você editou 1 foto deste evento no Lightroom. Atualizar ela também? A sua edição fica guardada e volta com ⌘Z."
                 : "Você editou \(Format.photos(edited)) deste evento no Lightroom. Atualizar elas também? As suas edições ficam guardadas e voltam com ⌘Z.")
        }
    }
}

// MARK: - Falha (vidro flutuante sobre o conteúdo)

/// Por que o trabalho parou.
private struct FailureHUD: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    let reason: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.orange)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("O trabalho parou no meio")
                    .font(.headline)
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 180, idealWidth: 340, maxWidth: 360, alignment: .leading)
            Button("Fechar", systemImage: "xmark") { model.dismissJob(sessionID) }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
}

// MARK: - Célula

private struct PhotoCell: View {
    let photo: SessionPhoto
    let thumbnail: URL
    let isSelected: Bool
    @Environment(\.appearsActive) private var appearsActive

    private var selectionColor: Color { appearsActive ? .accentColor : .secondary }

    var body: some View {
        let rejected = photo.verdict == .reject
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(3 / 2, contentMode: .fit)
                .overlay { ThumbnailImage(url: thumbnail, contentMode: .fit) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                // Sempre nas cores da câmera (a edição P&B só aparece no Lightroom).
                .opacity(rejected ? 0.5 : 1)
                .overlay(alignment: .topLeading) { statusBadge(rejected: rejected) }
                .overlay(alignment: .bottomLeading) {
                    if photo.plan?.isMonochrome == true, !rejected { MonochromeTag() }
                }
                .overlay(alignment: .topTrailing) {
                    if photo.override != nil {
                        badge("hand.raised.fill", color: selectionColor)
                            .help("Revisada por você: mudar a seleção não muda esta foto")
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? selectionColor : Color.clear, lineWidth: 3)
                }

            HStack(spacing: 5) {
                Text(photo.id)
                    .font(.caption)
                    .foregroundStyle(isSelected ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
                ForEach(photo.effectiveDecision?.allReasons ?? [], id: \.self) { reason in
                    Image(systemName: reason.symbol)
                        .font(.caption)
                        .foregroundStyle(photo.effectiveDecision?.rejectReasons.contains(reason) == true ? Color.red : Color.orange)
                        .help(reason.label)
                }
                if photo.error != nil {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let plan = photo.plan, !rejected {
                    if !plan.suggestions.isEmpty {
                        Image(systemName: "rectangle.2.swap")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Tem outra versão para testar")
                    }
                    if plan.needsReview == true {
                        Image(systemName: "exclamationmark.bubble")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Vale conferir a edição")
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(photo.id), \(rejected ? "rejeitada" : "mantida")")
    }

    @ViewBuilder
    private func statusBadge(rejected: Bool) -> some View {
        if rejected {
            badge("xmark", color: .red)
                .help("Rejeitada")
        } else if photo.decision?.isSequencePick == true {
            badge("star.fill", color: .yellow)
                .help("Melhor foto da sequência")
        }
    }

    private func badge(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(color, in: Circle())
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .padding(7)
    }
}
