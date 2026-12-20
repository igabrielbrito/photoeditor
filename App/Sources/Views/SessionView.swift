import PhotoEditorCore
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

    func matches(_ photo: SessionPhoto) -> Bool {
        guard let plan = photo.plan else { return false }
        switch self {
        case .suggestions: return !plan.suggestions.isEmpty
        case .review: return plan.needsReview == true
        case .monochrome: return plan.isMonochrome
        }
    }
}

/// Revisão de um evento: grade de fotos (conteúdo, sem vidro), barra de
/// ferramentas de vidro com filtros e a ação principal, e um painel de
/// progresso flutuante enquanto a importação roda.
///
/// Atalhos iguais aos do Lightroom: P mantém, X rejeita, U desfaz, Espaço
/// abre a foto grande.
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
                        onCancel: { model.cancelImport(sessionID) },
                        onReview: { withAnimation(.smooth(duration: 0.5)) { model.dismissJob(sessionID) } },
                        onOpenLightroom: session.status == .ready ? { model.openInLightroom(session) } : nil
                    )
                    .transition(.opacity)
                } else {
                    content(session)
                        .overlay(alignment: .bottom) {
                            if let progress, !progress.isRunning, progress.phase != .done {
                                ProgressHUD(sessionID: sessionID, session: session, progress: progress)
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
                .task(id: sessionID) {
                    // Notas que você deu no Lightroom e fotos que estão só no iCloud.
                    model.refreshSession(sessionID)
                }
                .onAppear {
                    if model.demoOpensEditTuner {
                        model.demoOpensEditTuner = false
                        showingEditTuner = true
                    }
                    if model.demoOpensSelection {
                        model.demoOpensSelection = false
                        showingTuner = true
                    }
                    if model.demoOpensReview {
                        model.demoOpensReview = false
                        openReview(.all, start: visiblePhotos.dropFirst(14).first?.id)
                    }
                    if model.demoOpensPreview {
                        model.demoOpensPreview = false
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

    private func subtitle(_ session: ImportSession) -> String {
        var parts = [Format.shortDay(session.eventDate)]
        if session.status == .ready {
            parts.append("\(session.keptCount) mantidas")
            parts.append("\(session.rejectedCount) rejeitadas")
        } else {
            parts.append(Format.photos(session.photos.count))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Conteúdo

    @ViewBuilder
    private func content(_ session: ImportSession) -> some View {
        let analyzed = session.photos.contains(where: { $0.analysis != nil })
        if !analyzed {
            if progress?.isRunning == true {
                ContentUnavailableView {
                    Label(progress?.phase == .copying ? "Copiando fotos" : "Preparando", systemImage: progress?.phase == .copying ? "sdcard" : "sparkle.magnifyingglass")
                } description: {
                    Text("As fotos aparecem aqui assim que forem analisadas.")
                }
            } else {
                ContentUnavailableView {
                    Label("Sem fotos analisadas", systemImage: "photo.on.rectangle")
                } description: {
                    Text("A importação foi interrompida antes da análise.")
                } actions: {
                    if model.pendingAnalysisCount(session) > 0 {
                        Button("Continuar Análise") { model.resumeAnalysis(session.id) }
                            .buttonStyle(.glassProminent)
                    }
                }
            }
        } else if visiblePhotos.isEmpty {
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
        } else {
            grid(session)
        }
    }

    private func grid(_ session: ImportSession) -> some View {
        let photos = visiblePhotos
        let thumbnails = AppInfo.thumbnailsDirectory(for: session.id)
        return GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if model.reopeningLightroom == sessionID || model.lightroomNeedsReopen(session) {
                            LightroomReopenBanner(sessionID: sessionID)
                        }
                        if let missing = model.cloudOnly[sessionID], missing > 0 {
                            CloudOnlyBanner(session: session, count: missing)
                        }
                        if let edits = model.lightroomEdits[sessionID], edits > 0 {
                            LearnFromLightroomBanner(count: edits) { model.learn(fromSession: sessionID) }
                                .disabled(model.learning != nil)
                        }
                        TipView(keysTip)
                            .tipBackground(.fill.quinary)
                        if session.status == .ready {
                            ReviewProgressBar(
                                reviewed: model.reviewedCount(session),
                                total: session.photos.filter { $0.analysis != nil }.count,
                                onReviewRemaining: { openReview(.remaining, start: nil) },
                                onReviewAll: { openReview(scopeForFilter, start: selectedID) }
                            )
                        }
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
        case "u": model.setVerdict(photo.decision?.verdict, for: [photo.id], in: sessionID)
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
                Toggle("Só as que Faltam Revisar (\(model.photosLeftToReview(session)))", systemImage: "hand.raised.slash", isOn: $onlyUnreviewed)
                Divider()
                Picker("Motivo", selection: $reason) {
                    Label("Qualquer motivo", systemImage: "circle.dashed").tag(CullReason?.none)
                    Divider()
                    ForEach(CullReason.allCases, id: \.self) { reason in
                        Label("\(reason.pluralLabel) (\(session.count(of: reason)))", systemImage: reason.symbol)
                            .tag(Optional(reason))
                    }
                }
                .pickerStyle(.inline)
                Picker("Pré-edição", selection: $editFilter) {
                    Label("Qualquer edição", systemImage: "circle.dashed").tag(EditFilter?.none)
                    Divider()
                    ForEach(EditFilter.allCases, id: \.self) { item in
                        Label("\(item.label) (\(session.photos.filter(item.matches).count))", systemImage: item.symbol)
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
                openReview(.remaining, start: nil)
            } label: {
                Label("Revisar", systemImage: "rectangle.stack")
            }
            .disabled(showsStage || session.status != .ready)
            .help("Revisar uma a uma as fotos que faltam (→ mantém, ← rejeita)")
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
                SelectionTuner(sessionID: sessionID, initial: model.cullingSettings(for: session))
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
            Button {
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
            .buttonStyle(.glassProminent)
            .disabled(session.status != .ready || model.reopeningLightroom != nil)
            .popoverTip(lightroomTip)
            .help("Abre o Lightroom e mostra a pasta do evento (o caminho fica copiado)")
            .confirmationDialog("Reabrir o Lightroom?", isPresented: $confirmingReopen) {
                Button("Reabrir o Lightroom") { model.reopenLightroom(sessionID) }
                Button("Só Mostrar o Lightroom") { model.openInLightroom(session) }
            } message: {
                Text("O Lightroom ainda mostra os ajustes anteriores: ele só lê o que mudou aqui quando é aberto de novo. Reabrir fecha o Lightroom (como o ⌘Q) e abre de novo neste evento.")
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
                if model.pendingAnalysisCount(session) > 0 && progress?.isRunning != true {
                    Button("Continuar Análise (\(model.pendingAnalysisCount(session)))", systemImage: "play.circle") { model.resumeAnalysis(session.id) }
                }
                if model.outdatedAnalysisCount(session) > 0 && progress?.isRunning != true {
                    Button("Atualizar Análise (\(model.outdatedAnalysisCount(session)))", systemImage: "sparkle.magnifyingglass") { model.reanalyze(session.id) }
                        .help("Analisa de novo só as fotos importadas por uma versão anterior: foco nos olhos, tons, rosto, cor, cena e expressão")
                }
                Button("Analisar Tudo de Novo", systemImage: "sparkles.rectangle.stack") { model.reanalyze(session.id, all: true) }
                    .disabled(session.status != .ready || progress?.isRunning == true)
                    .help("Refaz a análise de todas as fotos, a seleção e a pré-edição. Suas escolhas manuais e as fotos já editadas no Lightroom continuam como estão.")
                Divider()
                Button("Aprender com as Correções no Lightroom", systemImage: "sparkles") { model.learn(fromSession: session.id) }
                    .disabled(session.status != .ready || model.learning != nil)
                Button("Refazer com o Perfil Atual", systemImage: "arrow.clockwise") { model.reprocess(session.id) }
                    .disabled(session.status != .ready || model.replanning.contains(session.id))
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
                Button("Remover da Lista", systemImage: "minus.circle", role: .destructive) { model.forgetSession(session.id) }
                    .disabled(progress?.isRunning == true)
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
}

// MARK: - Progresso (vidro flutuante sobre o conteúdo)

private struct ProgressHUD: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID
    let session: ImportSession
    let progress: JobProgress

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .symbolEffect(.pulse, isActive: progress.isRunning)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline)
                    Spacer(minLength: 16)
                    if progress.isRunning, let remaining = progress.remainingSeconds {
                        Text(Format.duration(remaining))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                if progress.isRunning {
                    ProgressView(value: progress.fraction)
                }
                if !detail.isEmpty {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 180, idealWidth: 340, maxWidth: 360)

            if progress.isRunning {
                Button("Cancelar") { model.cancelImport(sessionID) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .fixedSize()
            } else {
                Button("Fechar", systemImage: "xmark") { model.dismissJob(sessionID) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .task(id: progress.phase) {
            // "Pronto" some sozinho depois de alguns segundos.
            guard progress.phase == .done else { return }
            try? await Task.sleep(for: .seconds(8))
            model.dismissJob(sessionID)
        }
    }

    private var title: String {
        if progress.phase == .done { return "\(session.eventName) está pronto" }
        return progress.title
    }

    private var symbol: String {
        switch progress.phase {
        case .scanning: return "magnifyingglass"
        case .copying: return "sdcard"
        case .analyzing: return "sparkle.magnifyingglass"
        case .refining: return "scope"
        case .deciding: return "square.stack.3d.up"
        case .writing: return "square.and.pencil"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private var tint: Color {
        switch progress.phase {
        case .done: return .green
        case .failed: return .orange
        case .cancelled: return .secondary
        default: return .accentColor
        }
    }

    private var detail: String {
        switch progress.phase {
        case .copying:
            return "\(Format.size(progress.bytesDone)) de \(Format.size(progress.bytesTotal)) · cada arquivo é conferido"
        case .analyzing:
            return "Nitidez, exposição, rostos e cenas parecidas, tudo neste Mac"
        case .writing:
            return "Gravando preset, ajustes e marcações nos XMP"
        case .done:
            return "\(session.keptCount) mantidas · \(session.rejectedCount) rejeitadas · já pode abrir no Lightroom"
        case .cancelled:
            return "As fotos copiadas até aqui continuam na pasta do evento."
        default:
            return ""
        }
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

/// Quantas fotos você já revisou e o atalho para revisar as que faltam.
struct ReviewProgressBar: View {
    let reviewed: Int
    let total: Int
    var onReviewRemaining: () -> Void
    var onReviewAll: () -> Void

    private var left: Int { max(total - reviewed, 0) }

    var body: some View {
        // Larga: tudo numa linha. Estreita: os botões descem.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                icon
                summary
                Spacer(minLength: 12)
                buttons
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    icon
                    summary
                }
                buttons
            }
        }
        .padding(14)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var icon: some View {
        Image(systemName: left == 0 ? "checkmark.circle.fill" : "rectangle.stack")
            .font(.title2)
            .foregroundStyle(left == 0 ? Color.green : Color.secondary)
            .accessibilityHidden(true)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(left == 0 ? "Todas as \(total.formatted()) fotos revisadas" : "\(reviewed.formatted()) de \(total.formatted()) revisadas · faltam \(left.formatted())")
                .font(.headline)
                .monospacedDigit()
            ProgressView(value: Double(reviewed), total: Double(max(total, 1)))
                .frame(maxWidth: 360)
            Text("→ mantém, ← rejeita e já passa para a próxima. As fotos revisadas ficam como você deixou e ensinam o app.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 260, alignment: .leading)
    }

    private var buttons: some View {
        HStack {
            if left > 0 {
                Button("Revisar as que Faltam", systemImage: "play.fill", action: onReviewRemaining)
                    .controlSize(.large)
                    .fixedSize()
            }
            Button(left > 0 ? "Revisar Todas" : "Revisar de Novo", action: onReviewAll)
                .controlSize(.large)
                .fixedSize()
        }
    }
}
