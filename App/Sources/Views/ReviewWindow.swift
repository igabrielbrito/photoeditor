import AppKit
import PhotoEditorCore
import QuartzCore
import SwiftUI

/// Quais fotos entram na revisão.
enum ReviewScope: Hashable, CaseIterable {
    case remaining
    case all
    case kept
    case rejected

    func matches(_ photo: SessionPhoto) -> Bool {
        switch self {
        case .remaining: return photo.override == nil
        case .all: return true
        case .kept: return photo.verdict == .keep
        case .rejected: return photo.verdict == .reject
        }
    }
}

/// O que a janela de revisão deve mostrar ao abrir.
struct ReviewRequest: Equatable {
    var scope: ReviewScope
    var startID: String?
    var id = UUID()
}

/// Prévias grandes já abertas. A revisão abre as próximas antes de você
/// chegar nelas, então passar de foto é instantâneo.
@MainActor
final class PreviewCache {
    static let shared = PreviewCache()
    static let size = 2400
    private let cache = NSCache<NSURL, NSImage>()
    private var tasks: [URL: Task<NSImage?, Never>] = [:]

    init() {
        cache.countLimit = 18
        cache.totalCostLimit = 360 * 1024 * 1024
    }

    func cached(_ url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func load(_ url: URL, priority: TaskPriority = .userInitiated) async -> NSImage? {
        if let image = cached(url) { return image }
        if let task = tasks[url] { return await task.value }
        let task = Task.detached(priority: priority) { () -> NSImage? in
            guard let cg = PhotoAnalyzer.preview(of: url, maxSize: PreviewCache.size) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        tasks[url] = task
        let image = await task.value
        tasks[url] = nil
        if let image {
            cache.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
    }

    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil && tasks[url] == nil {
            Task { _ = await self.load(url, priority: .utility) }
        }
    }
}

/// Revisão rápida, numa janela própria: foto grande, tira de miniaturas
/// embaixo e a contagem do que falta revisar.
///
/// - → ou P mantém, ← ou X rejeita (e passa para a próxima);
/// - Return ou Espaço aceita o que o app decidiu;
/// - ↑ ↓ e a roda do mouse andam sem decidir;
/// - arrastar a foto (ou deslizar no trackpad) para a direita mantém, para a esquerda rejeita;
/// - com "Decidir com o Mouse", basta levar o ponteiro do centro até a borda.
struct ReviewWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    let sessionID: UUID

    @State private var scope: ReviewScope = .remaining
    @State private var queue: [String] = []
    @State private var index = 0
    @State private var finished = false
    @State private var history: [(photoID: String, override: Verdict?)] = []
    @State private var flight: Flight?
    @State private var showingShortcuts = false
    @State private var confirmingMarkAll = false
    @State private var window: NSWindow?
    @State private var scrollMonitor: Any?
    @State private var scrollState = ScrollState()
    @State private var swipeOffset: CGFloat = 0
    @State private var gestureProgress: Double = 0
    @State private var flashes = 0
    @State private var flashKeep = true
    @AppStorage("reviewMouseGestures") private var mouseGestures = true
    @AppStorage("reviewShortcutsShown") private var shortcutsShown = false
    @FocusState private var focused: Bool

    private var session: ImportSession? { model.session(sessionID) }

    var body: some View {
        if let session {
            let photos = Dictionary(session.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let current = queue.indices.contains(index) ? photos[queue[index]] : nil
            VStack(spacing: 0) {
                ReviewStage(
                    session: session,
                    photo: finished ? nil : current,
                    flight: flight,
                    mouseGestures: mouseGestures,
                    swipeOffset: swipeOffset,
                    gestureProgress: $gestureProgress,
                    onDecide: { verdict in _ = decide(verdict) }
                )
                .overlay {
                    if finished { completion(session) }
                }
                Filmstrip(session: session, queue: queue, photos: photos, index: finished ? nil : index) { position in
                    finished = false
                    index = position
                }
            }
            .background(Color.black)
            .overlay {
                SwipeGlow(state: glowState)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            .preferredColorScheme(.dark)
            .navigationTitle("Revisão")
            .navigationSubtitle(subtitle(session))
            .toolbar { toolbar(session) }
            .background(WindowReader(window: $window))
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.rightArrow) { decide(.keep) }
            .onKeyPress(.leftArrow) { decide(.reject) }
            .onKeyPress(.upArrow) { step(-1) }
            .onKeyPress(.downArrow) { step(1) }
            .onKeyPress(.return) { accept() }
            .onKeyPress(.space) { accept() }
            .onKeyPress(characters: CharacterSet(charactersIn: "pxuzPXUZ?")) { press in
                switch press.characters.lowercased() {
                case "p": return decide(.keep)
                case "x": return decide(.reject)
                case "z": return undo()
                case "u": return unlock()
                case "?":
                    showingShortcuts.toggle()
                    return .handled
                default: return .ignored
                }
            }
            .onAppear {
                focused = true
                if let request = model.reviewRequests.removeValue(forKey: sessionID) {
                    start(request)
                } else {
                    rebuild(scope, startID: nil)
                }
                installScrollMonitor()
                if !shortcutsShown || AppInfo.isDemo {
                    shortcutsShown = true
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        showingShortcuts = true
                    }
                }
            }
            .onChange(of: model.reviewRequests[sessionID]) { _, request in
                guard let request else { return }
                model.reviewRequests[sessionID] = nil
                start(request)
            }
            .onChange(of: index) { prefetch() }
            .onChange(of: queue) { prefetch() }
            .onDisappear {
                if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
                scrollMonitor = nil
                model.reviewClosed(sessionID)
            }
            .confirmationDialog("Marcar como revisadas as \(model.photosLeftToReview(session).formatted()) fotos que faltam?", isPresented: $confirmingMarkAll) {
                Button("Marcar como Revisadas") {
                    model.markAllReviewed(sessionID)
                    rebuild(scope, startID: nil)
                }
            } message: {
                Text("Cada foto fica com a decisão que tem agora, deixa de mudar quando você mexer na seleção e passa a ensinar o app.")
            }
        } else {
            ContentUnavailableView("Evento não encontrado", systemImage: "photo.on.rectangle")
                .frame(minWidth: 500, minHeight: 300)
        }
    }

    /// Brilho verde/vermelho em volta da janela (HDR quando a animação da análise usa HDR).
    private var glowState: SwipeGlowState {
        let policy = model.glowPolicy
        return SwipeGlowState(
            progress: gestureProgress,
            flashes: flashes,
            flashKeep: flashKeep,
            hdr: policy.hdr,
            headroomFactor: policy.enabled ? policy.headroomFactor : 1,
            frameRate: policy.enabled ? policy.frameRate : 60
        )
    }

    private func subtitle(_ session: ImportSession) -> String {
        let total = session.photos.filter { $0.analysis != nil }.count
        let reviewed = model.reviewedCount(session)
        let name = session.eventName.isEmpty ? "Sem nome" : session.eventName
        return "\(name) · \(reviewed.formatted()) de \(total.formatted()) revisadas · faltam \((total - reviewed).formatted())"
    }

    // MARK: - Barra de ferramentas

    @ToolbarContentBuilder
    private func toolbar(_ session: ImportSession) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Revisar", selection: Binding(get: { scope }, set: { rebuild($0, startID: nil) })) {
                Text("Faltam (\(model.photosLeftToReview(session).formatted()))").tag(ReviewScope.remaining)
                Text("Todas").tag(ReviewScope.all)
                Text("Mantidas").tag(ReviewScope.kept)
                Text("Rejeitadas").tag(ReviewScope.rejected)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Quais fotos revisar")
        }

        ToolbarItem {
            Button("Desfazer", systemImage: "arrow.uturn.backward") { _ = undo() }
                .disabled(history.isEmpty)
                .keyboardShortcut("z", modifiers: .command)
                .help("Desfaz a última escolha e volta para aquela foto (Z)")
        }

        ToolbarItem {
            Toggle(isOn: $mouseGestures) {
                Label("Decidir com o Mouse", systemImage: "cursorarrow.motionlines")
            }
            .toggleStyle(.button)
            .help(mouseGestures
                  ? "Ligado: um movimento curto do ponteiro para a direita mantém, para a esquerda rejeita"
                  : "Decidir só movendo o ponteiro para os lados, sem clicar")
        }

        ToolbarItem {
            Menu {
                Button("Atalhos", systemImage: "keyboard") { showingShortcuts = true }
                Divider()
                Button("Marcar as que Faltam como Revisadas…", systemImage: "checkmark.circle") { confirmingMarkAll = true }
                    .disabled(model.photosLeftToReview(session) == 0)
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
                .help("Fecha a revisão (Esc). O app aprende com o que você decidiu.")
        }
    }

    // MARK: - Fim da fila

    private func completion(_ session: ImportSession) -> some View {
        let left = model.photosLeftToReview(session)
        return VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(queue.isEmpty ? "Nada para revisar aqui" : "Fim desta lista")
                .font(.title2.weight(.semibold))
            Text(left == 0 ? "Todas as fotos do evento já foram revisadas." : "Ainda faltam \(Format.photos(left)) para revisar neste evento.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if session.status == .ready {
                LearningStatusLabel(state: model.selectionLearning[session.profileID], session: session)
                    .frame(maxWidth: 380)
            }
            HStack {
                if left > 0, scope != .remaining {
                    Button("Revisar as que Faltam") { rebuild(.remaining, startID: nil) }
                } else if !queue.isEmpty {
                    Button("Voltar ao Começo") {
                        finished = false
                        index = 0
                    }
                }
                Button("Concluir") { close() }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: 460)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - Ações

    private func start(_ request: ReviewRequest) {
        rebuild(request.scope, startID: request.startID)
    }

    /// Monta a fila (fixa enquanto você revisa: decidir não tira a foto da lista).
    private func rebuild(_ newScope: ReviewScope, startID: String?) {
        scope = newScope
        let photos = (session?.photos ?? []).filter { $0.analysis != nil }
        queue = photos.filter(newScope.matches).map(\.id)
        index = startID.flatMap { queue.firstIndex(of: $0) } ?? 0
        finished = queue.isEmpty
        swipeOffset = 0
    }

    private var currentPhoto: SessionPhoto? {
        guard !finished, queue.indices.contains(index) else { return nil }
        return session?.photos.first(where: { $0.id == queue[index] })
    }

    @discardableResult
    private func decide(_ verdict: Verdict) -> KeyPress.Result {
        guard let photo = currentPhoto else { return .ignored }
        history.append((photo.id, photo.override))
        if history.count > 500 { history.removeFirst(history.count - 500) }
        flight = Flight(photoID: photo.id, direction: verdict == .keep ? 1 : -1, startOffset: swipeOffset)
        model.setVerdict(verdict, for: [photo.id], in: sessionID)
        swipeOffset = 0
        gestureProgress = 0
        flashKeep = verdict == .keep
        flashes += 1
        advance()
        return .handled
    }

    /// Aceita o que o app decidiu (a foto conta como revisada).
    private func accept() -> KeyPress.Result {
        guard let photo = currentPhoto else { return finished ? .ignored : .handled }
        return decide(photo.verdict)
    }

    private func advance() {
        if index + 1 < queue.count {
            index += 1
        } else {
            withAnimation(.smooth) { finished = true }
        }
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        guard !queue.isEmpty else { return .ignored }
        if finished {
            finished = false
            index = queue.count - 1
            return .handled
        }
        index = min(max(index + delta, 0), queue.count - 1)
        return .handled
    }

    private func undo() -> KeyPress.Result {
        guard let last = history.popLast() else { return .ignored }
        model.setVerdict(last.override, for: [last.photoID], in: sessionID)
        if let position = queue.firstIndex(of: last.photoID) { index = position }
        finished = false
        return .handled
    }

    /// U: a foto volta a ser decidida pelo app (deixa de contar como revisada).
    private func unlock() -> KeyPress.Result {
        guard let photo = currentPhoto, photo.override != nil else { return .ignored }
        history.append((photo.id, photo.override))
        model.setVerdict(nil, for: [photo.id], in: sessionID)
        return .handled
    }

    private func close() {
        dismissWindow(id: "review", value: sessionID)
    }

    private func prefetch() {
        guard let session, !queue.isEmpty else { return }
        let folder = session.folderURL
        var urls: [URL] = []
        for offset in [1, 2, 3, 4, 5, 6, -1, -2] {
            let position = index + offset
            if queue.indices.contains(position) { urls.append(folder.appendingPathComponent(queue[position])) }
        }
        PreviewCache.shared.prefetch(urls)
    }

    // MARK: - Roda do mouse e trackpad

    /// Gesto do trackpad em andamento.
    /// Quanto os dedos andam no trackpad para decidir.
    static let swipeDistance: CGFloat = 80

    struct ScrollState {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var decided = false
    }

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let consumed = MainActor.assumeIsolated { processScroll(event) }
            return consumed ? nil : event
        }
    }

    /// true = a revisão usou o evento.
    private func processScroll(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        // A tira de miniaturas (embaixo) rola normalmente.
        if event.locationInWindow.y < Filmstrip.height + 4 { return false }
        handleScroll(event)
        return true
    }

    private func handleScroll(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else {
            // Roda do mouse: cada "clique" da roda é uma foto.
            let delta = event.scrollingDeltaY
            if abs(delta) >= 0.5 { _ = step(delta < 0 ? 1 : -1) }
            return
        }
        // Inércia depois de soltar os dedos: ignora.
        if !event.momentumPhase.isEmpty { return }
        if event.phase.contains(.began) { scrollState = ScrollState() }
        scrollState.x += event.scrollingDeltaX
        scrollState.y += event.scrollingDeltaY
        let horizontal = abs(scrollState.x) > abs(scrollState.y)
        if horizontal, !scrollState.decided {
            // Deslizar para os lados: a foto acompanha os dedos e sai ao passar do limite
            // (um movimento curto já decide).
            swipeOffset = scrollState.x / Self.swipeDistance * ReviewStage.fullOffset
            if abs(scrollState.x) > Self.swipeDistance {
                scrollState.decided = true
                decide(scrollState.x > 0 ? .keep : .reject)
            }
        } else if !horizontal {
            swipeOffset = 0
            // Para cima e para baixo: anda pelas fotos.
            while abs(scrollState.y) >= 45 {
                _ = step(scrollState.y < 0 ? 1 : -1)
                scrollState.y -= scrollState.y < 0 ? -45 : 45
            }
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            scrollState = ScrollState()
            withAnimation(.snappy) { swipeOffset = 0 }
        }
    }
}

/// Uma foto saindo da tela depois da decisão (não bloqueia a próxima).
struct Flight: Equatable, Identifiable {
    var photoID: String
    /// 1 = direita (mantida), -1 = esquerda (rejeitada).
    var direction: CGFloat
    var startOffset: CGFloat = 0
    var id = UUID()
}

// MARK: - Foto grande

/// A foto atual, com as informações da decisão, os gestos e as fotos saindo.
private struct ReviewStage: View {
    let session: ImportSession
    let photo: SessionPhoto?
    let flight: Flight?
    let mouseGestures: Bool
    let swipeOffset: CGFloat
    @Binding var gestureProgress: Double
    var onDecide: (Verdict) -> Void

    /// Deslocamento da foto quando o gesto chega ao ponto de decidir.
    static let fullOffset: CGFloat = 150

    @State private var dragOffset: CGFloat = 0
    @State private var dragging = false
    @State private var hoverOffset: CGFloat = 0
    @State private var stroke = HoverStroke()
    @State private var flights: [Flight] = []

    private var offset: CGFloat { dragging ? dragOffset : (swipeOffset != 0 ? swipeOffset : hoverOffset) }

    /// Avanço do gesto até decidir (−1 rejeitar … 1 manter).
    private func progress(width: CGFloat) -> Double {
        let full = dragging ? Self.dragDistance(width: width) : Self.fullOffset
        return Double(max(-1, min(1, offset / full)))
    }

    static func dragDistance(width: CGFloat) -> CGFloat { max(90, width * 0.07) }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let photo {
                    ReviewImage(folder: session.folderURL, thumbnails: AppInfo.thumbnailsDirectory(for: session.id), photoID: photo.id)
                        .id(photo.id)
                        .padding(.horizontal, 28)
                        .padding(.top, 76)
                        .padding(.bottom, 44)
                        .offset(x: offset)
                        .rotationEffect(.degrees(Double(offset) / 45), anchor: .bottom)
                        .overlay { stamp(width: geometry.size.width) }
                } else {
                    Color.clear
                }
                ForEach(flights) { item in
                    FlyingPhoto(folder: session.folderURL, thumbnails: AppInfo.thumbnailsDirectory(for: session.id), flight: item, width: geometry.size.width)
                        .padding(.horizontal, 28)
                        .padding(.top, 76)
                        .padding(.bottom, 44)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) { if let photo { info(photo) } }
            .overlay(alignment: .topTrailing) { if let photo { verdictBadge(photo) } }
            .overlay(alignment: .bottom) { hints }
            .gesture(drag(width: geometry.size.width))
            .onContinuousHover { phase in hover(phase, size: geometry.size) }
            .onChange(of: progress(width: geometry.size.width)) { _, value in gestureProgress = value }
            .onChange(of: flight) { _, new in
                guard let new else { return }
                flights.append(new)
                hoverOffset = 0
                dragOffset = 0
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    flights.removeAll { $0.id == new.id }
                }
            }
            .onChange(of: photo?.id) {
                hoverOffset = 0
            }
        }
    }

    // MARK: Informações

    private func info(_ photo: SessionPhoto) -> some View {
        let decision = photo.decision
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(photo.id).font(.headline)
                if let date = photo.analysis?.captureDate {
                    Text(date.formatted(.dateTime.hour().minute().second()))
                        .foregroundStyle(.secondary)
                }
                if photo.plan?.isMonochrome == true {
                    Text("Edição P&B").foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text("App:")
                    .foregroundStyle(.secondary)
                Text((decision?.verdict ?? .keep) == .keep ? "Manter" : "Rejeitar")
                    .fontWeight(.semibold)
                    .foregroundStyle((decision?.verdict ?? .keep) == .keep ? Color.green : Color.red)
                if let chance = decision?.keepChance {
                    Text("· \(Format.percent(chance)) de chance de você manter")
                        .foregroundStyle(.secondary)
                }
            }
            if let override = photo.override {
                Label("Você: \(override == .keep ? "Manter" : "Rejeitar")", systemImage: "hand.raised.fill")
                    .foregroundStyle(override == .keep ? Color.green : Color.red)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(16)
        .allowsHitTesting(false)
    }

    private func verdictBadge(_ photo: SessionPhoto) -> some View {
        let keep = photo.verdict == .keep
        let decision = photo.decision
        return VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: keep ? "checkmark" : "xmark")
                    .fontWeight(.bold)
                Text(photo.override == nil ? (keep ? "Mantida pelo app" : "Rejeitada pelo app") : (keep ? "Mantida" : "Rejeitada"))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background((keep ? Color.green : Color.red).opacity(photo.override == nil ? 0.45 : 0.9), in: Capsule())

            // Os motivos do app, um por cartão (vermelho: rejeitou; laranja: só um aviso).
            ForEach(decision?.rejectReasons ?? [], id: \.self) { reason in
                reasonChip(reason, tint: .red)
            }
            ForEach(decision?.flags ?? [], id: \.self) { reason in
                reasonChip(reason, tint: .orange)
            }
        }
        .padding(18)
        .allowsHitTesting(false)
    }

    private func reasonChip(_ reason: CullReason, tint: Color) -> some View {
        Label(reason.label, systemImage: reason.symbol)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.8), lineWidth: 1.5))
    }

    /// "MANTER" / "REJEITAR" aparecendo enquanto a foto vai para o lado.
    @ViewBuilder
    private func stamp(width: CGFloat) -> some View {
        let progress = min(1, abs(offset) / (dragging ? Self.dragDistance(width: width) : Self.fullOffset))
        if offset != 0, progress > 0.15 {
            let keep = offset > 0
            Text(keep ? "MANTER" : "REJEITAR")
                .font(.system(size: 38, weight: .heavy, design: .rounded))
                .foregroundStyle(keep ? Color.green : Color.red)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(keep ? Color.green : Color.red, lineWidth: 4))
                .rotationEffect(.degrees(keep ? -12 : 12))
                .opacity(progress)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: keep ? .leading : .trailing)
                .padding(.horizontal, 70)
                .allowsHitTesting(false)
        }
    }

    private var hints: some View {
        Text(mouseGestures
             ? "Mova o ponteiro: direita mantém, esquerda rejeita  ·  → mantém  ·  ← rejeita  ·  Return aceita o do app  ·  roda: navegar  ·  Z desfaz"
             : "→ mantém  ·  ← rejeita  ·  Return aceita o do app  ·  ↑ ↓ ou roda: navegar  ·  arraste a foto para os lados  ·  Z desfaz")
            .font(.caption)
            .foregroundStyle(Color.white.opacity(0.6))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            .allowsHitTesting(false)
    }

    // MARK: Gestos

    /// Arrastar a foto para os lados (como um cartão).
    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard photo != nil else { return }
                dragging = true
                dragOffset = value.translation.width
            }
            .onEnded { value in
                let distance = value.translation.width
                let predicted = value.predictedEndTranslation.width
                dragging = false
                if abs(distance) > Self.dragDistance(width: width) || abs(predicted) > max(280, width * 0.24) {
                    onDecide((abs(distance) > 30 ? distance : predicted) > 0 ? .keep : .reject)
                } else {
                    withAnimation(.snappy) { dragOffset = 0 }
                }
            }
    }

    /// Decidir só com o ponteiro: um movimento curto para um lado decide.
    /// Não precisa voltar ao centro: depois de decidir, uma pausa curta (ou
    /// meio segundo) arma o próximo gesto de onde o ponteiro estiver. Subir ou
    /// descer só recomeça a contagem, não cancela nada.
    private func hover(_ phase: HoverPhase, size: CGSize) {
        guard mouseGestures, photo != nil, !dragging else {
            if hoverOffset != 0 { withAnimation(.snappy) { hoverOffset = 0 } }
            return
        }
        switch phase {
        case let .active(point):
            let now = CACurrentMediaTime()
            let paused = now - stroke.lastMove > HoverStroke.pause
            stroke.lastMove = now
            if stroke.waiting {
                // Depois de decidir: espera uma pausa (ou meio segundo) para armar de novo.
                guard paused || now - stroke.decidedAt > 0.65 else { return }
                stroke.waiting = false
                stroke.anchor = point
            }
            guard let anchor = stroke.anchor, !paused else {
                stroke.anchor = point
                if hoverOffset != 0 { withAnimation(.snappy) { hoverOffset = 0 } }
                return
            }
            var dx = point.x - anchor.x
            let dy = point.y - anchor.y
            // Mais vertical que horizontal: recomeça daqui (sem sair da revisão).
            if abs(dy) > abs(dx) * 1.5 + 40 {
                stroke.anchor = point
                if hoverOffset != 0 { withAnimation(.snappy) { hoverOffset = 0 } }
                return
            }
            let distance = HoverStroke.distance(width: size.width)
            // Voltando no sentido contrário: o ponto de partida acompanha
            // (voltar não decide o lado oposto de uma vez).
            if let peak = stroke.peak, abs(dx) < abs(peak) - distance * 0.35, (dx > 0) == (peak > 0) {
                stroke.anchor = point
                stroke.peak = nil
                dx = 0
            }
            if stroke.peak == nil || abs(dx) > abs(stroke.peak ?? 0) { stroke.peak = dx }
            let progress = max(-1, min(1, dx / distance))
            hoverOffset = progress * Self.fullOffset
            if abs(progress) >= 1 {
                stroke.waiting = true
                stroke.decidedAt = now
                stroke.anchor = nil
                stroke.peak = nil
                onDecide(progress > 0 ? .keep : .reject)
            }
        case .ended:
            stroke.anchor = nil
            stroke.peak = nil
            if hoverOffset != 0 { withAnimation(.snappy) { hoverOffset = 0 } }
        }
    }
}

/// Um gesto do ponteiro em andamento.
private struct HoverStroke {
    var anchor: CGPoint?
    var peak: CGFloat?
    var lastMove: CFTimeInterval = 0
    var waiting = false
    var decidedAt: CFTimeInterval = 0
    /// Parar o ponteiro por esse tempo começa um gesto novo.
    static let pause: CFTimeInterval = 0.18

    /// Quanto o ponteiro anda para decidir (curto, como um gesto do trackpad).
    static func distance(width: CGFloat) -> CGFloat { min(170, max(100, width * 0.08)) }
}

/// A foto grande: aparece na hora com a miniatura e troca pela prévia em
/// alta resolução assim que ela fica pronta (normalmente já está, aberta antes).
private struct ReviewImage: View {
    let url: URL
    let thumbnail: URL
    @State private var image: NSImage?

    init(folder: URL, thumbnails: URL, photoID: String) {
        url = folder.appendingPathComponent(photoID)
        thumbnail = thumbnails.appendingPathComponent(photoID + ".jpg")
        _image = State(initialValue: PreviewCache.shared.cached(folder.appendingPathComponent(photoID)))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ThumbnailImage(url: thumbnail, contentMode: .fit)
                    .aspectRatio(3 / 2, contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            guard image == nil else { return }
            image = await PreviewCache.shared.load(url)
        }
    }
}

/// Foto saindo para o lado depois da decisão.
private struct FlyingPhoto: View {
    let folder: URL
    let thumbnails: URL
    let flight: Flight
    let width: CGFloat
    @State private var gone = false

    var body: some View {
        let url = folder.appendingPathComponent(flight.photoID)
        let image = PreviewCache.shared.cached(url) ?? ThumbnailCache.shared.image(for: thumbnails.appendingPathComponent(flight.photoID + ".jpg"))
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            Image(systemName: flight.direction > 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 90))
                .foregroundStyle(Color.white, flight.direction > 0 ? Color.green : Color.red)
                .opacity(gone ? 0 : 0.9)
        }
        .offset(x: gone ? flight.direction * width * 1.1 : flight.startOffset)
        .rotationEffect(.degrees(gone ? Double(flight.direction) * 16 : Double(flight.startOffset) / 45), anchor: .bottom)
        .opacity(gone ? 0 : 1)
        .onAppear {
            withAnimation(.easeIn(duration: 0.3)) { gone = true }
        }
    }
}

// MARK: - Tira de miniaturas

/// As fotos em sequência (como no Aperture), com a atual no meio.
private struct Filmstrip: View {
    static let height: CGFloat = 104
    let session: ImportSession
    let queue: [String]
    let photos: [String: SessionPhoto]
    let index: Int?
    var onSelect: (Int) -> Void

    var body: some View {
        let thumbnails = AppInfo.thumbnailsDirectory(for: session.id)
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(queue.enumerated()), id: \.element) { position, id in
                        FilmstripCell(
                            photo: photos[id],
                            thumbnail: thumbnails.appendingPathComponent(id + ".jpg"),
                            isCurrent: position == index
                        )
                        .id(id)
                        .onTapGesture { onSelect(position) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            .frame(height: Self.height)
            .background(.bar)
            .onChange(of: index) { _, new in
                guard let new, queue.indices.contains(new) else { return }
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(queue[new], anchor: .center) }
            }
            .onAppear {
                if let index, queue.indices.contains(index) { proxy.scrollTo(queue[index], anchor: .center) }
            }
            .onChange(of: queue) {
                if let index, queue.indices.contains(index) { proxy.scrollTo(queue[index], anchor: .center) }
            }
        }
    }
}

private struct FilmstripCell: View {
    let photo: SessionPhoto?
    let thumbnail: URL
    let isCurrent: Bool
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let rejected = photo?.verdict == .reject
        let reviewed = photo?.override != nil
        let color: Color = rejected ? .red : .green
        ThumbnailImage(url: thumbnail, contentMode: .fill)
            .frame(width: 102, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(rejected ? 0.5 : 1)
            .overlay(alignment: .bottomTrailing) {
                // Bolinha cheia: revisada por você. Anel: decisão do app.
                ZStack {
                    Circle().fill(reviewed ? color : Color.black.opacity(0.4))
                    Circle().strokeBorder(color, lineWidth: 2)
                }
                .frame(width: 11, height: 11)
                .padding(5)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isCurrent ? (appearsActive ? Color.accentColor : Color.gray) : Color.clear, lineWidth: 3)
            }
            .scaleEffect(isCurrent ? 1.06 : 1)
            .help(photo.map { "\($0.id) · \(rejected ? "rejeitada" : "mantida")\(reviewed ? " por você" : " pelo app")" } ?? "")
            .accessibilityLabel(photo.map { "\($0.id), \(rejected ? "rejeitada" : "mantida")" } ?? "")
    }
}

// MARK: - Atalhos

/// Os atalhos da revisão (aparece na primeira vez e no menu Mais).
struct ReviewShortcuts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Revisão rápida")
                .font(.headline)
            Text("Cada escolha já passa para a próxima foto. As fotos que você revisa ficam como você deixou e ensinam o app.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                row("→  P", "Manter")
                row("←  X", "Rejeitar")
                row("Return", "Aceitar o que o app decidiu")
                row("↑  ↓", "Foto anterior / próxima, sem decidir")
                row("Z", "Desfazer a última escolha")
                row("U", "Voltar à decisão do app")
                row("Esc", "Concluir")
            }
            Divider()
            Label("Arraste a foto (ou deslize dois dedos no trackpad) para a direita para manter e para a esquerda para rejeitar.", systemImage: "hand.draw")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Label("Com \"Decidir com o Mouse\" ligado, basta levar o ponteiro do centro da foto até a borda. Volte ao centro para a próxima.", systemImage: "cursorarrow.motionlines")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Label("A roda do mouse anda pelas fotos. Clique numa miniatura para ir até ela.", systemImage: "computermouse")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 380)
    }

    private func row(_ key: String, _ action: String) -> some View {
        GridRow {
            Text(key)
                .font(.callout.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .gridColumnAlignment(.center)
            Text(action)
        }
    }
}

/// Dá acesso à janela (para a roda do mouse só valer nesta janela).
private struct WindowReader: NSViewRepresentable {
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
