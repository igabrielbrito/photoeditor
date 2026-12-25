import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Revisão rápida, numa janela própria: foto grande, tira de miniaturas
/// embaixo e a contagem do que falta revisar. As teclas estão em `PhotoCommand`.
///
/// Também dá para decidir com o mouse (um movimento para um dos lados),
/// arrastando a foto ou deslizando dois dedos no trackpad. Quanto a mão precisa
/// andar está nos Ajustes (`GestureSensitivity`).
struct ReviewWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.appearsActive) private var appearsActive
    let sessionID: UUID

    /// A fila, depois que as fotos do evento estão abertas.
    @State private var list: ReviewList?
    @State private var closeUp = false
    @State private var showsEdit = false
    @State private var motion = ReviewMotion()
    @State private var showingShortcuts = false
    @State private var window: NSWindow?
    @State private var scrollMonitor: Any?
    @AppStorage("reviewShortcutsShown") private var shortcutsShown = false
    @FocusState private var focused: Bool

    private var session: ImportSession? { model.session(sessionID) }

    var body: some View {
        Group {
            if let session {
                if let list, session.isLoaded {
                    review(session, list)
                } else {
                    ProgressView("Abrindo as fotos…")
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView("Este evento não está mais na lista", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .navigationTitle("Revisão")
        .navigationSubtitle(session.map(subtitle) ?? "")
        .background(WindowReader(window: $window))
        .appAlert(model, review: sessionID)
        .onChange(of: model.alert == nil) { if model.alert == nil { focused = true } }
        .onChange(of: model.preferences.gestureSensitivity, initial: true) { motion.sensitivity = model.preferences.gestureSensitivity }
        .task {
            model.hold(sessionID)
            await model.loadPhotos(of: sessionID)
            let list = ReviewList(model: model, event: sessionID)
            list.open(model.reviewRequests.removeValue(forKey: sessionID) ?? ReviewRequest(scope: .remaining))
            self.list = list
            installScrollMonitor()
            if Demo.showsEdit {
                try? await Task.sleep(for: .milliseconds(500))
                showsEdit = true
                return
            }
            guard !shortcutsShown || Demo.showsReviewKeys else { return }
            shortcutsShown = true
            try? await Task.sleep(for: .milliseconds(500))
            showingShortcuts = true
        }
        // Com a revisão na frente, as outras janelas esperam uma pausa sua.
        .onChange(of: appearsActive, initial: true) { model.reviewMoved(toFront: appearsActive, of: sessionID) }
        .onDisappear {
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
            scrollMonitor = nil
            model.dismissQuestion(inReviewOf: sessionID)
            model.reviewMoved(toFront: false, of: sessionID)
            model.letGo(sessionID)
            model.reviewClosed(sessionID)
        }
    }

    @ViewBuilder private func parts(_ session: ImportSession, _ list: ReviewList) -> some View {
        if Demo.hides("vazia") {
            Color.black
        } else if Demo.hides("ilha") {
            Island(content: photoAndStrip(session, list).environment(model).environment(model.preferences))
        } else {
            photoAndStrip(session, list)
        }
    }

    private func photoAndStrip(_ session: ImportSession, _ list: ReviewList) -> some View {
        VStack(spacing: 0) {
            CurrentPhoto(
                list: list,
                event: sessionID,
                folder: session.folderURL,
                thumbnails: model.place.thumbnails(for: sessionID),
                motion: motion,
                mouseGestures: model.preferences.decidesWithPointer,
                paused: showingShortcuts,
                closeUp: closeUp,
                showsEdit: showsEdit,
                photographer: { analysis in session.summary.cameras.count > 1 ? model.photographer(analysis.camera, in: session) : nil },
                onArrive: arrived,
                onDecide: decide
            )
            .overlay {
                if list.isFinished { completion(session, list) }
            }
            Filmstrip(list: list, thumbnails: model.place.thumbnails(for: sessionID))
        }
    }

    private func review(_ session: ImportSession, _ list: ReviewList) -> some View {
        parts(session, list)
        .overlay {
            ReviewGlow(motion: motion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .toolbar { if !Demo.hides("fundo") { toolbar(session, list) } }
        .background { if Demo.hides("fundo") { Color.clear.toolbar { toolbar(session, list) } } }
        .background { if Demo.hides("vistas") { Ballast() } }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .all, action: press)
        .onAppear { focused = true }
        .onChange(of: model.reviewRequests[sessionID]) { _, request in
            guard let request else { return }
            model.reviewRequests[sessionID] = nil
            list.open(request)
            motion.reset()
        }
        .onChange(of: model.lastUndone) { _, undone in
            if let undone, list.follow(undone) { motion.reset() }
        }
        .onChange(of: session.summary.decided) { list.addNewPhotos() }
        .onChange(of: list.queue) { openAhead() }
        .onChange(of: appearsActive) {
            guard !appearsActive, !Demo.showsEdit else { return }
            closeUp = false
            showsEdit = false
        }
    }

    private func subtitle(_ session: ImportSession) -> String {
        let summary = session.summary
        let name = session.eventName.isEmpty ? tr("Sem nome") : session.eventName
        let left = summary.toReview == 0 ? tr("tudo revisado") : tr("\(Format.number(summary.reviewed)) de \(Format.number(summary.decided)) revisadas")
        return "\(name) · \(left)" + (model.isBusy(sessionID) ? tr(" · análise em andamento") : "")
    }

    // MARK: - Barra de ferramentas

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession, _ list: ReviewList) -> some ToolbarContent {
        let summary = session.summary
        ToolbarItem(placement: .principal) {
            Picker("Revisar", selection: Binding(get: { list.scope }, set: { show($0) })) {
                Text("Faltam \(Format.number(summary.toReview))").tag(ReviewScope.remaining)
                Text("Todas").tag(ReviewScope.all)
                Text("Mantidas").tag(ReviewScope.kept)
                Text("Rejeitadas").tag(ReviewScope.rejected)
                if !list.chosen.isEmpty { Text("Escolhidas").tag(ReviewScope.chosen) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Quais fotos revisar")
        }

        ToolbarItem {
            Button("Desfazer", systemImage: "arrow.uturn.backward") { undo() }
                .disabled(!canUndo)
                .help("Desfaz a última escolha e volta para aquela foto (Z)")
        }

        ToolbarItem {
            Toggle(isOn: Bindable(model.preferences).decidesWithPointer) {
                Label("Decidir com o Ponteiro", systemImage: "cursorarrow.motionlines")
            }
            .toggleStyle(.button)
            .help(model.preferences.decidesWithPointer
                  ? "Ligado: levar o ponteiro para a direita mantém, para a esquerda rejeita"
                  : "Decidir só movendo o ponteiro para os lados, sem clicar")
        }

        ToolbarItem {
            Menu {
                Button("Atalhos", systemImage: "keyboard") { showingShortcuts = true }
                Picker("Sensibilidade dos Gestos", systemImage: "hand.draw", selection: Bindable(model.preferences).gestureSensitivity) {
                    ForEach(GestureSensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                Divider()
                Button("Marcar as que Faltam como Revisadas", systemImage: "checkmark.circle") {
                    model.edit(sessionID) {
                        model.markAllReviewed(sessionID)
                        show(list.scope)
                    }
                }
                .disabled(summary.toReview == 0)
                .help("Saem da fila do jeito que estão. O app não aprende com elas, e dá para desfazer.")
            } label: {
                Label("Mais", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .popover(isPresented: $showingShortcuts, arrowEdge: .bottom) { ReviewShortcuts() }
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            Button("Pronto") { close() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.cancelAction)
                .help("Fecha a revisão (Esc)")
        }
    }

    // MARK: - Fim da fila

    private func completion(_ session: ImportSession, _ list: ReviewList) -> some View {
        let summary = session.summary, left = summary.toReview, isBusy = model.isBusy(sessionID)
        return VStack(spacing: 14) {
            Image(systemName: left == 0 ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(left == 0 ? (isBusy ? "Tudo revisado até aqui" : "Tudo revisado") : (list.queue.isEmpty ? "Nada para revisar aqui" : "Fim desta lista"))
                .font(.title2.weight(.semibold))
            Text(left == 0
                 ? (isBusy ? "As fotos em análise entram aqui quando ficarem prontas." : "\(Format.kept(summary.kept)) e \(Format.rejected(summary.rejected)).")
                 : (left == 1 ? "Ainda falta revisar 1 foto neste evento." : "Ainda faltam \(Format.photos(left)) para revisar neste evento."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if session.status == .ready {
                LearningStatusLabel(state: model.selectionLearning[session.profileID], session: session)
                    .frame(maxWidth: 380)
            }
            HStack {
                if !list.queue.isEmpty {
                    Button("Voltar ao Começo") { list.restart() }
                }
                if left > 0 {
                    Button("Pronto") { close() }
                    Button("Revisar as que Faltam") { show(.remaining) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Pronto") { close() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 480)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - Teclas

    private func press(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]),
              let key = PhotoCommand.Key(press),
              let command = PhotoCommand.command(for: key, in: .review) else { return .ignored }
        switch command {
        case .closeUp:
            closeUp = press.phase != .up && list?.current != nil
        case .edited:
            showsEdit = press.phase != .up && list?.current != nil
        case .previous, .next:
            // Andar pode repetir com a tecla segurada; decidir, não.
            guard press.phase != .up else { return .ignored }
            step(command == .next ? 1 : -1)
        case _ where press.phase != .down:
            return .handled
        case .keep: decide(.keep)
        case .reject: decide(.reject)
        case .accept: accept()
        case .automatic: returnToAutomatic()
        case .undo: undo()
        case .shortcuts: showingShortcuts.toggle()
        case .open, .deselect, .finish: return .ignored
        }
        return .handled
    }

    private func decide(_ verdict: Verdict) {
        guard let photo = list?.photo else { return }
        choose(verdict, for: photo) { model.setVerdict(verdict, for: [photo.id], in: sessionID) }
    }

    /// Aceita o que o app decidiu (a foto conta como revisada).
    private func accept() {
        guard let photo = list?.photo else { return }
        choose(photo.verdict, for: photo) { model.confirmVerdict(of: photo.id, in: sessionID) }
    }

    /// A foto sai para o lado e a próxima chega. Num evento concluído, ela
    /// volta para o lugar e só vai depois de você confirmar.
    private func choose(_ verdict: Verdict, for photo: SessionPhoto, _ action: @escaping () -> Void) {
        if session?.isConcluded == true { motion.putBack() }
        model.edit(sessionID) {
            motion.launch(photo.id, verdict: verdict)
            action()
            if list?.current == photo.id { advance() }
        }
    }

    /// A foto volta a ser decidida pelo app (deixa de contar como revisada).
    private func returnToAutomatic() {
        guard let photo = list?.photo, photo.override != nil else { return }
        model.setVerdict(nil, for: [photo.id], in: sessionID)
    }

    private func advance() {
        guard let list else { return }
        // No fim da lista, o resumo aparece aos poucos.
        if list.isLast { withAnimation(.smooth) { list.advance() } } else { list.advance() }
    }

    private func step(_ delta: Int) {
        motion.reset()
        list?.step(delta)
    }

    /// Outra lista de fotos, a partir da primeira.
    private func show(_ scope: ReviewScope) {
        list?.show(scope)
        motion.reset()
    }

    // MARK: - Desfazer

    /// Aqui o Z só desfaz o que foi feito neste evento.
    private var canUndo: Bool { model.nextUndoEvent == sessionID }

    private func undo() {
        if canUndo { model.undo() } else { NSSound.beep() }
    }

    private func close() {
        dismissWindow(id: "review", value: sessionID)
    }

    // MARK: - Outra foto à vista

    private func arrived() {
        if closeUp { closeUp = false }
        if showsEdit { showsEdit = false }
        openAhead()
    }

    /// As próximas fotos já ficam abertas quando você chega nelas.
    private func openAhead() {
        guard let session, let list else { return }
        let folder = session.folderURL
        PreviewCache.shared.prefetch(list.nearby.map { folder.file($0) })
    }

    // MARK: - Roda do mouse e trackpad

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let consumed = MainActor.assumeIsolated { scroll(event) }
            return consumed ? nil : event
        }
    }

    /// true = a revisão usou o evento.
    private func scroll(_ event: NSEvent) -> Bool {
        // A tira de miniaturas (embaixo) rola normalmente.
        guard let window, event.window === window, !showingShortcuts, event.locationInWindow.y >= Filmstrip.height + 4 else { return false }
        guard event.hasPreciseScrollingDeltas else {
            // Roda do mouse: cada "clique" da roda é uma foto.
            if abs(event.scrollingDeltaY) >= 0.5 { step(event.scrollingDeltaY < 0 ? 1 : -1) }
            return true
        }
        let result = motion.scroll(event)
        if result.steps != 0 { step(result.steps) }
        if let verdict = result.verdict { decide(verdict) }
        return true
    }
}

extension PhotoCommand.Key {
    init?(_ press: KeyPress) {
        switch press.key {
        case .leftArrow: self = .left
        case .rightArrow: self = .right
        case .upArrow: self = .up
        case .downArrow: self = .down
        case .return: self = .returnKey
        case .space: self = .space
        case .escape: self = .escape
        default:
            guard let letter = press.characters.lowercased().first else { return nil }
            self = .letter(letter)
        }
    }
}

/// Brilho verde ou vermelho em volta da janela (HDR quando a animação da
/// análise usa HDR).
private struct ReviewGlow: View {
    @Environment(AppModel.self) private var model
    let motion: ReviewMotion

    var body: some View {
        let policy = model.glowPolicy
        SwipeGlow(state: SwipeGlowState(
            progress: motion.progress,
            flashes: motion.flashes,
            flashKeep: motion.flashKeep,
            hdr: policy.hdr,
            headroomFactor: policy.enabled ? policy.headroomFactor : 1,
            frameRate: policy.enabled ? policy.frameRate : 60
        ))
    }
}

// MARK: - A foto à vista

/// Fica à parte da janela: andar só refaz isto e duas miniaturas da tira, e não
/// a barra de ferramentas.
private struct CurrentPhoto: View {
    let list: ReviewList
    let event: UUID
    let folder: URL
    let thumbnails: URL
    let motion: ReviewMotion
    let mouseGestures: Bool
    let paused: Bool
    let closeUp: Bool
    let showsEdit: Bool
    let photographer: (PhotoAnalysis) -> String?
    let onArrive: () -> Void
    let onDecide: (Verdict) -> Void

    var body: some View {
        ReviewStage(
            photo: list.photo,
            folder: folder,
            thumbnails: thumbnails,
            motion: motion,
            mouseGestures: mouseGestures,
            paused: paused,
            closeUp: closeUp,
            photographer: photographer,
            editOf: showsEdit ? event : nil,
            onDecide: onDecide
        )
        .onChange(of: list.current, initial: true) { onArrive() }
    }
}

// MARK: - Tira de miniaturas

/// As fotos em sequência (como no Aperture), com a atual no meio.
private struct Filmstrip: View {
    static let height: CGFloat = 104
    let list: ReviewList
    let thumbnails: URL

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(list.queue, id: \.self) { id in
                        FilmstripPhoto(id: id, list: list, thumbnail: thumbnails.file(id + ".jpg"))
                            .id(id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            .frame(height: Self.height)
            .background(.bar)
            .background { FilmstripFollower(list: list, proxy: proxy) }
            .onAppear { center(proxy) }
            .onChange(of: list.queue) { center(proxy) }
        }
    }

    private func center(_ proxy: ScrollViewProxy) {
        if let current = list.current { proxy.scrollTo(current, anchor: .center) }
    }
}

/// Leva a tira até a foto à vista, sem refazer as miniaturas.
private struct FilmstripFollower: View {
    let list: ReviewList
    let proxy: ScrollViewProxy

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: list.current) { _, new in
                guard let new else { return }
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(new, anchor: .center) }
            }
    }
}

/// Uma miniatura, que olha sozinha a decisão e se é a foto à vista.
private struct FilmstripPhoto: View {
    let id: String
    let list: ReviewList
    let thumbnail: URL

    var body: some View {
        let photo = list.photo(id)
        FilmstripCell(
            description: photo?.spokenDescription ?? id,
            thumbnail: thumbnail,
            verdict: photo.flatMap { $0.isDecided ? $0.verdict : nil },
            isYours: photo?.isReviewedByHand == true,
            isCurrent: id == list.current
        )
        .equatable()
        .onTapGesture { list.go(to: id) }
        .accessibilityAction { list.go(to: id) }
    }
}

private struct FilmstripCell: View, Equatable {
    let description: String
    let thumbnail: URL
    /// nil = ainda não escolhida.
    let verdict: Verdict?
    let isYours: Bool
    let isCurrent: Bool
    @Environment(\.appearsActive) private var appearsActive

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.description == b.description && a.thumbnail == b.thumbnail && a.verdict == b.verdict && a.isYours == b.isYours && a.isCurrent == b.isCurrent
    }

    var body: some View {
        ThumbnailImage(url: thumbnail, contentMode: .fill)
            .frame(width: 102, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(verdict == .reject ? 0.5 : 1)
            .overlay(alignment: .bottomTrailing) {
                if let verdict {
                    VerdictMark(isRejected: verdict == .reject, isYours: isYours)
                        .padding(4)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isCurrent ? (appearsActive ? Color.accentColor : Color.gray) : Color.clear, lineWidth: 3)
            }
            .scaleEffect(isCurrent ? 1.06 : 1)
            .help(description)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// ✓ ou ✕. Cheio: você decidiu. Só o contorno: decisão do app.
struct VerdictMark: View {
    let isRejected: Bool
    let isYours: Bool
    var size: CGFloat = 16

    var body: some View {
        let color: Color = isRejected ? .red : .green
        Image(systemName: isRejected ? "xmark" : "checkmark")
            .font(.system(size: size * 0.5, weight: .heavy))
            .foregroundStyle(isYours ? Color.white : color)
            .frame(width: size, height: size)
            .background(isYours ? (isRejected ? Color.rejectFill : .keepFill) : Color.black.opacity(0.65), in: Circle())
            .overlay(Circle().strokeBorder(color, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

// MARK: - Atalhos

/// Os atalhos da revisão (aparece na primeira vez e no menu Mais).
struct ReviewShortcuts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Revisão rápida")
                .font(.headline)
            Text("Cada escolha já passa para a próxima foto. O que você decide fica como está e ensina o app.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            KeyGuide(place: .review)
            Divider()
            tip(tr("Leve o ponteiro de um lado para o outro, num movimento só: para a direita mantém, para a esquerda rejeita. Pare um instante antes de cada um."), symbol: "cursorarrow.motionlines")
            tip(tr("Ou arraste a foto, ou deslize dois dedos no trackpad: ela é decidida quando você solta. Se está sensível demais, ou de menos, mude no menu Mais."), symbol: "hand.draw")
            tip(tr("A roda do mouse anda pelas fotos sem decidir. Clique numa miniatura para ir até ela."), symbol: "computermouse")
        }
        .padding(18)
        .frame(width: 400)
    }

    private func tip(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// As teclas de um lugar e o que cada uma faz, direto da lista do app.
struct KeyGuide: View {
    let place: PhotoCommand.Place

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            ForEach(PhotoCommand.commands(in: place), id: \.self) { command in
                GridRow {
                    HStack(spacing: 5) {
                        ForEach(command.keys(in: place), id: \.self) { key in
                            Text(key.label)
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                    .gridColumnAlignment(.trailing)
                    Text(command.label)
                }
            }
        }
    }
}

/// Dá acesso à janela (para a roda do mouse só valer nesta janela).
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if window !== nsView.window {
            DispatchQueue.main.async { window = nsView.window }
        }
    }
}

/// EXPERIÊNCIA: a foto e a tira numa árvore à parte da barra.
struct Island<Content: View>: NSViewRepresentable {
    let content: Content

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let view = NSHostingView(rootView: content)
        view.sizingOptions = []
        return view
    }

    func updateNSView(_ view: NSHostingView<Content>, context: Context) { view.rootView = content }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<Content>, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 900, height: proposal.height ?? 600)
    }
}

/// EXPERIÊNCIA: muitas vistas vazias.
struct Ballast: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        for _ in 0..<600 { view.addSubview(NSView()) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
