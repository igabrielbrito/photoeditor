import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Revisão rápida, numa janela própria: foto grande, tira de miniaturas
/// embaixo e a contagem do que falta revisar. As teclas estão em `PhotoCommand`.
///
/// Também dá para decidir com o mouse (um movimento curto para um dos lados),
/// arrastando a foto ou deslizando dois dedos no trackpad.
struct ReviewWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.appearsActive) private var appearsActive
    let sessionID: UUID

    @State private var scope: ReviewScope = .remaining
    /// As fotos escolhidas na grade, se a revisão foi aberta com elas.
    @State private var chosen: [String] = []
    /// Fixa enquanto você revisa: decidir não tira a foto da lista.
    @State private var queue: [String] = []
    /// Onde cada foto da fila está no evento.
    @State private var positions: [String: Int] = [:]
    @State private var index = 0
    @State private var finished = false
    @State private var isReady = false
    @State private var closeUp = false
    @State private var showsEdit = false
    @State private var motion = ReviewMotion()
    @State private var showingShortcuts = false
    @State private var window: NSWindow?
    @State private var scrollMonitor: Any?
    @AppStorage("reviewMouseGestures") private var mouseGestures = true
    @AppStorage("reviewShortcutsShown") private var shortcutsShown = false
    @FocusState private var focused: Bool

    private var session: ImportSession? { model.session(sessionID) }

    var body: some View {
        Group {
            if let session {
                if isReady, session.isLoaded {
                    review(session)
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
        .task {
            model.hold(sessionID)
            await model.loadPhotos(of: sessionID)
            start(model.reviewRequests.removeValue(forKey: sessionID) ?? ReviewRequest(scope: .remaining))
            isReady = true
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
            model.reviewMoved(toFront: false, of: sessionID)
            model.letGo(sessionID)
            model.reviewClosed(sessionID)
        }
    }

    private func review(_ session: ImportSession) -> some View {
        VStack(spacing: 0) {
            ReviewStage(
                photo: finished ? nil : current,
                folder: session.folderURL,
                thumbnails: model.place.thumbnails(for: sessionID),
                showsCamera: session.summary.cameras.count > 1,
                motion: motion,
                mouseGestures: mouseGestures && !showingShortcuts,
                closeUp: closeUp,
                editOf: showsEdit ? sessionID : nil,
                onDecide: decide
            )
            .overlay {
                if finished { completion(session) }
            }
            Filmstrip(
                queue: queue,
                current: finished || !queue.indices.contains(index) ? nil : queue[index],
                thumbnails: model.place.thumbnails(for: sessionID),
                photo: { photo($0, in: session) }
            ) { id in
                guard let position = queue.firstIndex(of: id) else { return }
                finished = false
                index = position
            }
        }
        .overlay {
            ReviewGlow(motion: motion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .toolbar { toolbar(session) }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .all, action: press)
        .onAppear { focused = true }
        .onChange(of: model.reviewRequests[sessionID]) { _, request in
            guard let request else { return }
            model.reviewRequests[sessionID] = nil
            start(request)
        }
        .onChange(of: model.lastUndone) { _, undone in
            if let undone { show(undone) }
        }
        .onChange(of: session.summary.decided) { addNewPhotos() }
        .onChange(of: index) { arrived() }
        .onChange(of: queue) { arrived() }
        .onChange(of: appearsActive) {
            guard !appearsActive, !Demo.showsEdit else { return }
            closeUp = false
            showsEdit = false
        }
    }

    private func subtitle(_ session: ImportSession) -> String {
        let summary = session.summary
        let name = session.eventName.isEmpty ? "Sem nome" : session.eventName
        let left = summary.toReview == 0 ? "tudo revisado" : "\(Format.number(summary.reviewed)) de \(Format.number(summary.decided)) revisadas"
        return "\(name) · \(left)" + (model.isBusy(sessionID) ? " · análise em andamento" : "")
    }

    // MARK: - Barra de ferramentas

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession) -> some ToolbarContent {
        let summary = session.summary
        ToolbarItem(placement: .principal) {
            Picker("Revisar", selection: Binding(get: { scope }, set: { rebuild($0, startID: nil) })) {
                Text("Faltam \(Format.number(summary.toReview))").tag(ReviewScope.remaining)
                Text("Todas").tag(ReviewScope.all)
                Text("Mantidas").tag(ReviewScope.kept)
                Text("Rejeitadas").tag(ReviewScope.rejected)
                if !chosen.isEmpty { Text("Escolhidas").tag(ReviewScope.chosen) }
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
            Toggle(isOn: $mouseGestures) {
                Label("Decidir com o Mouse", systemImage: "cursorarrow.motionlines")
            }
            .toggleStyle(.button)
            .help(mouseGestures
                  ? "Ligado: um movimento curto e rápido do ponteiro para a direita mantém, para a esquerda rejeita"
                  : "Decidir só movendo o ponteiro para os lados, sem clicar")
        }

        ToolbarItem {
            Menu {
                Button("Atalhos", systemImage: "keyboard") { showingShortcuts = true }
                Divider()
                Button("Marcar as que Faltam como Revisadas", systemImage: "checkmark.circle") {
                    model.markAllReviewed(sessionID)
                    rebuild(scope, startID: nil)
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
            Button("Concluir") { close() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.cancelAction)
                .help("Fecha a revisão (Esc)")
        }
    }

    // MARK: - Fim da fila

    private func completion(_ session: ImportSession) -> some View {
        let summary = session.summary, left = summary.toReview, isBusy = model.isBusy(sessionID)
        return VStack(spacing: 14) {
            Image(systemName: left == 0 ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(left == 0 ? (isBusy ? "Tudo revisado até aqui" : "Tudo revisado") : (queue.isEmpty ? "Nada para revisar aqui" : "Fim desta lista"))
                .font(.title2.weight(.semibold))
            Text(left == 0
                 ? (isBusy ? "As fotos em análise entram aqui quando ficarem prontas." : "\(Format.kept(summary.kept)) e \(Format.rejected(summary.rejected)).")
                 : "\(Format.photos(left)) \(left == 1 ? "ainda falta" : "ainda faltam") revisar neste evento.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if session.status == .ready {
                LearningStatusLabel(state: model.selectionLearning[session.profileID], session: session)
                    .frame(maxWidth: 380)
            }
            HStack {
                if !queue.isEmpty {
                    Button("Voltar ao Começo") {
                        finished = false
                        index = 0
                    }
                }
                if left > 0 {
                    Button("Concluir") { close() }
                    Button("Revisar as que Faltam") { rebuild(.remaining, startID: nil) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Concluir") { close() }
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

    // MARK: - A fila

    private func start(_ request: ReviewRequest) {
        chosen = request.chosen
        rebuild(request.scope, startID: request.startID)
    }

    private func rebuild(_ newScope: ReviewScope, startID: String?) {
        scope = newScope
        let photos = session?.photos ?? []
        positions = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        if newScope == .chosen {
            queue = chosen.filter { positions[$0] != nil }
        } else {
            queue = model.reviewQueue(newScope, of: sessionID)
        }
        index = startID.flatMap { queue.firstIndex(of: $0) } ?? 0
        finished = queue.isEmpty
        motion.reset()
    }

    /// Outro cartão do evento terminou de ser analisado: as fotos novas entram
    /// no fim da fila, sem mexer na que você está vendo.
    private func addNewPhotos() {
        let photos = session?.photos ?? []
        positions = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(queue)
        let new = model.reviewQueue(scope, of: sessionID).filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        let wasFinished = finished
        queue += new
        if wasFinished {
            index = queue.count - new.count
            finished = false
        }
    }

    private func photo(_ id: String, in session: ImportSession) -> SessionPhoto? {
        if let position = positions[id], session.photos.indices.contains(position), session.photos[position].id == id { return session.photos[position] }
        return session.photos.first { $0.id == id }
    }

    private var current: SessionPhoto? {
        guard !finished, queue.indices.contains(index), let session else { return nil }
        return photo(queue[index], in: session)
    }

    // MARK: - Teclas

    private func press(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]),
              let key = PhotoCommand.Key(press),
              let command = PhotoCommand.command(for: key, in: .review) else { return .ignored }
        switch command {
        case .closeUp:
            closeUp = press.phase != .up && current != nil
        case .edited:
            showsEdit = press.phase != .up && current != nil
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
        guard let photo = current else { return }
        motion.launch(photo.id, verdict: verdict)
        model.setVerdict(verdict, for: [photo.id], in: sessionID)
        advance()
    }

    /// Aceita o que o app decidiu (a foto conta como revisada).
    private func accept() {
        guard let photo = current else { return }
        motion.launch(photo.id, verdict: photo.verdict)
        model.confirmVerdict(of: photo.id, in: sessionID)
        advance()
    }

    /// A foto volta a ser decidida pelo app (deixa de contar como revisada).
    private func returnToAutomatic() {
        guard let photo = current, photo.override != nil else { return }
        model.setVerdict(nil, for: [photo.id], in: sessionID)
    }

    private func advance() {
        if index + 1 < queue.count {
            index += 1
        } else {
            withAnimation(.smooth) { finished = true }
        }
    }

    private func step(_ delta: Int) {
        guard !queue.isEmpty else { return }
        motion.reset()
        if finished {
            finished = false
            index = queue.count - 1
        } else {
            index = min(max(index + delta, 0), queue.count - 1)
        }
    }

    // MARK: - Desfazer

    /// Aqui o Z só desfaz o que foi feito neste evento.
    private var canUndo: Bool { model.nextUndoEvent == sessionID }

    private func undo() {
        if canUndo { model.undo() } else { NSSound.beep() }
    }

    /// Volta para a foto que acabou de ser desfeita.
    private func show(_ undone: UndoneStep) {
        guard undone.event == sessionID else { return }
        if undone.photoIDs.count > 1, scope == .remaining {
            // Voltaram muitas de uma vez: entram de novo na fila.
            rebuild(scope, startID: undone.photoIDs.first)
        } else if let id = undone.photoIDs.first, let position = queue.firstIndex(of: id) {
            motion.reset()
            index = position
            finished = false
        }
    }

    private func close() {
        dismissWindow(id: "review", value: sessionID)
    }

    // MARK: - Abrir antes

    private func arrived() {
        closeUp = false
        showsEdit = false
        guard let session, !queue.isEmpty else { return }
        let folder = session.folderURL
        PreviewCache.shared.prefetch([1, 2, 3, 4, 5, 6, -1, -2].compactMap { offset in
            queue.indices.contains(index + offset) ? folder.appendingPathComponent(queue[index + offset]) : nil
        })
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
        // Inércia depois de soltar os dedos: ignora.
        guard event.momentumPhase.isEmpty else { return true }
        if event.phase.contains(.began) { motion.beginSwipe() }
        switch motion.swipe(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, naturalScrolling: event.isDirectionInvertedFromDevice) {
        case let .decide(direction): decide(direction == .right ? .keep : .reject)
        case let .step(count): step(count)
        case nil: break
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { motion.endSwipe() }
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

// MARK: - Tira de miniaturas

/// As fotos em sequência (como no Aperture), com a atual no meio.
private struct Filmstrip: View {
    static let height: CGFloat = 104
    let queue: [String]
    let current: String?
    let thumbnails: URL
    let photo: (String) -> SessionPhoto?
    var onSelect: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(queue, id: \.self) { id in
                        let photo = self.photo(id)
                        FilmstripCell(
                            description: photo?.spokenDescription ?? id,
                            thumbnail: thumbnails.appendingPathComponent(id + ".jpg"),
                            verdict: photo.flatMap { $0.isDecided ? $0.verdict : nil },
                            isYours: photo?.isReviewedByHand == true,
                            isCurrent: id == current
                        )
                        .equatable()
                        .id(id)
                        .onTapGesture { onSelect(id) }
                        .accessibilityAction { onSelect(id) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            .frame(height: Self.height)
            .background(.bar)
            .onChange(of: current) { _, new in
                guard let new else { return }
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(new, anchor: .center) }
            }
            .onAppear { center(proxy) }
            .onChange(of: queue) { center(proxy) }
        }
    }

    private func center(_ proxy: ScrollViewProxy) {
        if let current { proxy.scrollTo(current, anchor: .center) }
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
            tip("Mova o ponteiro de um lado para o outro, curto e rápido: para a direita mantém, para a esquerda rejeita. Pare um instante antes de cada movimento.", symbol: "cursorarrow.motionlines")
            tip("Ou arraste a foto, ou deslize dois dedos no trackpad.", symbol: "hand.draw")
            tip("A roda do mouse anda pelas fotos sem decidir. Clique numa miniatura para ir até ela.", symbol: "computermouse")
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
