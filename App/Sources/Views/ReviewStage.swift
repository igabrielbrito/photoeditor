import AppKit
import PhotoEditorCore
import PhotoEditorModel
import QuartzCore
import SwiftUI

/// Uma foto saindo da tela depois da decisão (não bloqueia a próxima).
struct Flight: Equatable, Identifiable {
    var photoID: String
    var verdict: Verdict
    var startOffset: CGFloat
    var id = UUID()

    /// 1 = direita (mantida), -1 = esquerda (rejeitada).
    var side: CGFloat { verdict == .keep ? 1 : -1 }
}

/// O movimento da foto durante os gestos. Fica fora da janela para mexer o
/// mouse não redesenhar a tela inteira.
@MainActor
@Observable
final class ReviewMotion {
    /// Deslocamento da foto quando o gesto chega ao ponto de decidir.
    static let fullOffset: CGFloat = 150

    /// Quanto a foto saiu do lugar.
    private(set) var offset: CGFloat = 0
    /// Quanto falta para decidir (−1 rejeitar … 1 manter).
    private(set) var progress = 0.0
    private(set) var flights: [Flight] = []
    /// Muda a cada decisão (o brilho atravessa a borda).
    private(set) var flashes = 0
    private(set) var flashKeep = true
    /// Onde o ponteiro está, para escolher o rosto de perto.
    private(set) var pointer: CGPoint?
    var tracksPointer = false {
        didSet { if !tracksPointer { pointer = nil } }
    }

    /// Quanto a mão precisa andar (nos Ajustes).
    @ObservationIgnored var sensitivity = GestureSensitivity.balanced {
        didSet {
            guard sensitivity != oldValue else { return }
            stroke = PointerGesture(sensitivity)
            fingers = nil
        }
    }

    @ObservationIgnored private var stroke = PointerGesture()
    @ObservationIgnored private var fingers: SwipeGesture?
    /// Rolagem de um aparelho que não diz quando o gesto começa nem termina.
    @ObservationIgnored private var wheel = 0.0
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var lastPoint: CGPoint?
    @ObservationIgnored private(set) var isDragging = false

    /// A foto foi decidida: ela sai para o lado e a próxima já está no lugar.
    func launch(_ photoID: String, verdict: Verdict) {
        let flight = Flight(photoID: photoID, verdict: verdict, startOffset: offset)
        flights.append(flight)
        flashKeep = verdict == .keep
        flashes += 1
        offset = 0
        progress = 0
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            flights.removeAll { $0.id == flight.id }
        }
    }

    /// Mudou de foto sem decidir: o gesto em andamento não vale para ela.
    func reset() {
        stroke.cancel()
        settling?.cancel()
        follow(0)
    }

    /// A foto acompanha a mão: no começo do gesto, quase nada.
    /// - Parameter offset: com o botão apertado, ela fica debaixo do ponteiro.
    private func follow(_ value: Double, offset newOffset: CGFloat? = nil) {
        let newOffset = newOffset ?? CGFloat(GestureSensitivity.follow(value)) * Self.fullOffset
        guard value != progress || newOffset != offset else { return }
        // Um toque no trackpad quando dá para soltar.
        if abs(value) >= 1, abs(progress) < 1, isDragging || fingers != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        progress = value
        offset = newOffset
    }

    /// A foto volta para o lugar.
    func putBack() {
        guard offset != 0 || progress != 0 else { return }
        withAnimation(.snappy) { follow(0) }
    }

    // MARK: - Ponteiro

    /// Decidir só com o ponteiro (`PointerGesture` separa o gesto do passeio).
    func hover(_ phase: HoverPhase, size: CGSize, decides: Bool, onDecide: @escaping (Verdict) -> Void) {
        guard case let .active(point) = phase else {
            lastPoint = nil
            if tracksPointer { pointer = nil }
            stroke.cancel()
            settling?.cancel()
            putBack()
            return
        }
        lastPoint = point
        if tracksPointer { pointer = point }
        guard decides, !isDragging, fingers == nil else {
            stroke.cancel()
            settling?.cancel()
            return
        }
        stroke.reach = PointerSpeed.reach(for: NSApp.currentEvent)
        apply(stroke.move(x: point.x, y: point.y, at: CACurrentMediaTime(), width: size.width, height: size.height), onDecide)
    }

    /// Começou a ver de perto: o rosto mais próximo do ponteiro.
    func startTracking() {
        tracksPointer = true
        pointer = lastPoint
        reset()
    }

    private func apply(_ update: PointerGesture.Update, _ onDecide: @escaping (Verdict) -> Void) {
        settling?.cancel()
        settling = nil
        if let direction = update.decision {
            onDecide(direction == .right ? .keep : .reject)
            return
        }
        if update.progress == 0 { putBack() } else { follow(update.progress) }
        guard let due = update.settlesAt else { return }
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, due - CACurrentMediaTime())))
            guard let self, !Task.isCancelled else { return }
            self.apply(self.stroke.settle(), onDecide)
        }
    }

    // MARK: - Arrastar

    func drag(_ translation: CGFloat, width: CGFloat) {
        isDragging = true
        follow(max(-1, min(1, Double(translation) / sensitivity.dragDistance(width: Double(width)))), offset: translation)
    }

    /// Soltou a foto. Devolve a decisão, se foi longe ou rápido o bastante.
    func drop(_ translation: CGFloat, predicted: CGFloat, width: CGFloat) -> Verdict? {
        isDragging = false
        guard abs(Double(translation)) > sensitivity.dragDistance(width: Double(width)) || abs(Double(predicted)) > sensitivity.flingDistance(width: Double(width)) else {
            stroke.cancel()
            putBack()
            return nil
        }
        let toTheRight = (abs(translation) > 30 ? translation : predicted) > 0
        stroke.release(toward: toTheRight ? .right : .left)
        return toTheRight ? .keep : .reject
    }

    // MARK: - Dois dedos no trackpad

    /// O que a rolagem fez: quantas fotos passar (para cima e para baixo) e a
    /// decisão, que só vem quando os dedos saem do trackpad.
    func scroll(_ event: NSEvent) -> (steps: Int, verdict: Verdict?) {
        // A inércia depois de soltar os dedos não conta.
        guard event.momentumPhase.isEmpty else { return (0, nil) }
        let phase = event.phase
        // Um aparelho que não diz quando o gesto termina só anda pelas fotos.
        if phase.isEmpty { return (walk(Double(event.scrollingDeltaY)), nil) }
        if phase.contains(.mayBegin) || phase.contains(.began) {
            stroke.cancel()
            settling?.cancel()
            fingers = SwipeGesture(sensitivity)
        }
        var steps = 0
        if phase.contains(.began) || phase.contains(.changed) {
            var gesture = fingers ?? SwipeGesture(sensitivity)
            steps = gesture.scroll(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY), inverted: !event.isDirectionInvertedFromDevice, at: event.timestamp)
            fingers = gesture
            follow(gesture.progress)
        }
        guard phase.contains(.ended) || phase.contains(.cancelled) else { return (steps, nil) }
        let direction = phase.contains(.cancelled) ? nil : fingers?.release(at: event.timestamp)
        fingers = nil
        guard let direction else {
            putBack()
            return (steps, nil)
        }
        return (steps, direction == .right ? .keep : .reject)
    }

    private func walk(_ delta: Double) -> Int {
        wheel -= delta
        let steps = Int(wheel / 45)
        wheel -= Double(steps) * 45
        return steps
    }
}

/// A velocidade do cursor nos Ajustes do Sistema, do trackpad e do mouse.
@MainActor
enum PointerSpeed {
    private static let trackpad = reach("com.apple.trackpad.scaling")
    private static let mouse = reach("com.apple.mouse.scaling")

    private static func reach(_ key: String) -> Double {
        GestureSensitivity.reach(pointerSpeed: UserDefaults.standard.object(forKey: key) as? Double)
    }

    static func reach(for event: NSEvent?) -> Double {
        guard let event, event.type == .mouseMoved else { return trackpad }
        return event.subtype == .touch ? trackpad : mouse
    }
}

// MARK: - Foto grande

/// A foto atual, com a decisão do app, os gestos e as fotos saindo.
struct ReviewStage: View {
    let photo: SessionPhoto?
    let folder: URL
    let thumbnails: URL
    let motion: ReviewMotion
    let mouseGestures: Bool
    /// Com a ajuda aberta, mover o ponteiro até ela não decide nada.
    let paused: Bool
    let closeUp: Bool
    /// Quem fotografou, com mais de uma câmera no evento.
    let photographer: (PhotoAnalysis) -> String?
    /// O evento, enquanto a tecla de ver com a edição está apertada.
    let editOf: UUID?
    var onDecide: (Verdict) -> Void

    private static let padding = EdgeInsets(top: 76, leading: 28, bottom: 44, trailing: 28)

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                if let photo {
                    MovingPhoto(motion: motion) {
                        ReviewImage(folder: folder, thumbnails: thumbnails, photoID: photo.id)
                            .id(photo.id)
                            .padding(Self.padding)
                    }
                    .opacity(closeUp ? 0 : 1)
                    if let editOf, !closeUp {
                        EditedPhoto(photo: photo, event: editOf, url: folder.file(photo.id), thumbnail: thumbnails.file(photo.id + ".jpg"))
                            .id(photo.id)
                            .padding(Self.padding)
                    }
                    if closeUp {
                        CloseUp(photo: photo, url: folder.file(photo.id), motion: motion, stage: size, padding: Self.padding)
                            .transition(.opacity)
                    }
                }
                Flights(motion: motion, folder: folder, thumbnails: thumbnails, width: size.width)
                    .padding(Self.padding)
                    .allowsHitTesting(false)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) { if let photo { name(photo) } }
            .overlay(alignment: .topTrailing) { if let photo { decision(photo) } }
            .overlay(alignment: .bottom) { if !closeUp { hints } }
            .gesture(drag(width: size.width))
            .onContinuousHover { phase in
                motion.hover(phase, size: size, decides: mouseGestures && !paused && photo != nil && !closeUp, onDecide: onDecide)
            }
            .animation(.easeOut(duration: 0.12), value: closeUp)
            .onChange(of: closeUp) {
                if closeUp { motion.startTracking() } else { motion.tracksPointer = false }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo?.spokenDescription ?? "")
        .accessibilityHidden(photo == nil)
        .accessibilityAction(named: "Manter") { onDecide(.keep) }
        .accessibilityAction(named: "Rejeitar") { onDecide(.reject) }
    }

    // MARK: Informações

    /// Qual é a foto: nome, hora e quem fotografou (com mais de uma câmera).
    private func name(_ photo: SessionPhoto) -> some View {
        var details: [String] = []
        if let date = photo.takenAt { details.append(Format.exactTime(date)) }
        if let name = photo.analysis.flatMap(photographer) { details.append(name) }
        if photo.plan?.isMonochrome == true { details.append(tr("edição em P&B")) }
        return HStack(spacing: 7) {
            Text(photo.id).fontWeight(.semibold)
            Text(details.joined(separator: " · "))
                .foregroundStyle(.white.opacity(0.75))
                .monospacedDigit()
        }
        .font(.subheadline)
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.7), in: Capsule())
        .padding(18)
        .allowsHitTesting(false)
    }

    /// O que está decidido, por quem e por quê.
    private func decision(_ photo: SessionPhoto) -> some View {
        let keep = photo.verdict == .keep, yours = photo.isReviewedByHand, isDecided = photo.isDecided
        let color: Color = isDecided ? (keep ? .green : .red) : .gray
        return VStack(alignment: .trailing, spacing: 6) {
            Label(photo.verdictText, systemImage: isDecided ? (keep ? "checkmark" : "xmark") : "hourglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                // Cheia: você decidiu. Só o contorno: decisão do app (como na tira).
                .background(yours ? (keep ? Color.keepFill : .rejectFill) : .black.opacity(0.7), in: Capsule())
                .overlay(Capsule().strokeBorder(color.opacity(yours ? 1 : 0.8), lineWidth: 1.5))
            // Os motivos do app, um por cartão (vermelho: rejeitou; laranja: só um aviso).
            ForEach(photo.decision?.rejectReasons ?? [], id: \.self) { reasonChip($0, tint: .red) }
            ForEach(photo.decision?.flags ?? [], id: \.self) { reasonChip($0, tint: .orange) }
            if let chance = photo.decision?.keepChance {
                Text("Pelo seu critério: \(Format.percent(chance)) de chance de manter")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.7), in: Capsule())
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
            .background(.black.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.8), lineWidth: 1.5))
    }

    private var hints: some View {
        let commands: [PhotoCommand] = [.keep, .reject, .accept, .closeUp, .edited, .undo]
        let keys = commands.map { $0.hint(in: .review) }
        return Text((keys + [mouseGestures ? tr("ponteiro para os lados também decide") : tr("arraste a foto para os lados")]).joined(separator: "  ·  "))
            .font(.caption)
            .foregroundStyle(Color.white.opacity(0.75))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(.black.opacity(0.7), in: Capsule())
            .padding(.horizontal, 18)
            .padding(.bottom, 9)
            .allowsHitTesting(false)
    }

    /// Arrastar a foto para os lados (como um cartão).
    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard photo != nil, !closeUp else { return }
                motion.drag(value.translation.width, width: width)
            }
            .onEnded { value in
                guard motion.isDragging else { return }
                if let verdict = motion.drop(value.translation.width, predicted: value.predictedEndTranslation.width, width: width) { onDecide(verdict) }
            }
    }
}

/// A foto acompanha o gesto. Só esta parte redesenha enquanto o ponteiro anda.
private struct MovingPhoto<Content: View>: View {
    let motion: ReviewMotion
    @ViewBuilder var content: Content

    var body: some View {
        content
            .offset(x: motion.offset)
            .rotationEffect(.degrees(Double(motion.offset) / 45), anchor: .bottom)
            .overlay { stamp }
    }

    /// "MANTER" / "REJEITAR" aparecendo enquanto a foto vai para o lado.
    @ViewBuilder
    private var stamp: some View {
        let strength = abs(motion.progress)
        if strength > 0.15 {
            let keep = motion.progress > 0
            Text(keep ? "MANTER" : "REJEITAR")
                .font(.system(size: 38, weight: .heavy, design: .rounded))
                .foregroundStyle(keep ? Color.green : Color.red)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(keep ? Color.green : Color.red, lineWidth: 4))
                .rotationEffect(.degrees(keep ? -12 : 12))
                .opacity(strength)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: keep ? .leading : .trailing)
                .padding(.horizontal, 70)
                .allowsHitTesting(false)
        }
    }
}

/// A foto grande: aparece na hora com a miniatura e troca pela prévia em alta
/// resolução assim que ela fica pronta (normalmente já está, aberta antes).
private struct ReviewImage: View {
    let url: URL
    let thumbnail: URL
    @State private var image: NSImage?

    init(folder: URL, thumbnails: URL, photoID: String) {
        url = folder.file(photoID)
        thumbnail = thumbnails.file(photoID + ".jpg")
        _image = State(initialValue: PreviewCache.shared.cached(folder.file(photoID)))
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

// MARK: - Com a edição

/// A foto com a edição, enquanto a tecla está apertada. A conta é feita só
/// aqui, em cima da foto que já está aberta: quem não usa não espera por ela.
private struct EditedPhoto: View {
    @Environment(AppModel.self) private var model
    let photo: SessionPhoto
    let event: UUID
    let url: URL
    /// No lugar da foto, se ela não abrir (disco desconectado, por exemplo).
    let thumbnail: URL
    @State private var image: NSImage?
    @State private var note = tr("Preparando a prévia da edição…")

    var body: some View {
        ZStack {
            if let image {
                // Com recorte, a foto da câmera sobraria em volta.
                Color.black
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Text(note)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.7), in: Capsule())
                .padding(.bottom, 14)
        }
        .allowsHitTesting(false)
        .task {
            guard let edit = await model.editPreview(of: photo, in: event), !edit.isNeutral else {
                note = tr("Esta foto não tem pré-edição.")
                return
            }
            guard let source = await PreviewCache.shared.load(url) ?? NSImage(contentsOf: thumbnail), let result = await EditRenderer.image(source, with: edit) else {
                note = tr("Não deu para montar a prévia desta foto.")
                return
            }
            image = result
            note = tr("Prévia aproximada da edição. No Lightroom ela fica um pouco diferente.")
        }
    }
}

// MARK: - De perto

/// O rosto em tamanho real, para conferir foco e olhos. Com mais de um rosto,
/// vale o que está perto do ponteiro.
private struct CloseUp: View {
    let photo: SessionPhoto
    let url: URL
    let motion: ReviewMotion
    let stage: CGSize
    let padding: EdgeInsets
    @Environment(\.displayScale) private var displayScale
    @State private var original: NSImage?
    @State private var failed = false

    var body: some View {
        let image = original ?? PreviewCache.shared.cachedOriginal(url) ?? PreviewCache.shared.cached(url)
        ZStack {
            if let image {
                let view = self.view(of: image)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: view.width, height: view.height)
                    .position(x: view.midX, y: view.midY)
                    .animation(.snappy(duration: 0.25), value: view)
            } else if failed {
                Text("A foto não abriu em tamanho real. O disco dela está conectado?")
                    .foregroundStyle(.white.opacity(0.75))
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .frame(width: stage.width, height: stage.height)
        .background(Color.black)
        .task(id: url) {
            original = await PreviewCache.shared.loadOriginal(url)
            failed = original == nil
        }
    }

    private func view(of image: NSImage) -> CloseUpView {
        let pixels = self.pixels(image)
        let area = (width: Double(stage.width), height: Double(stage.height))
        var pointer: (x: Double, y: Double)?
        if let point = motion.pointer {
            pointer = CloseUpView.position(
                of: (x: Double(point.x), y: Double(point.y)), pixels: pixels, in: area,
                insets: (top: Double(padding.top), leading: Double(padding.leading), bottom: Double(padding.bottom), trailing: Double(padding.trailing))
            )
        }
        return CloseUpView(pixels: pixels, faces: (photo.analysis?.faces ?? []).map(\.bounds), stage: area, displayScale: Double(displayScale), pointer: pointer)
    }

    /// O tamanho da foto de verdade, mesmo com a prévia menor na tela.
    private func pixels(_ image: NSImage) -> (width: Double, height: Double) {
        let width = Double(image.size.width), height = max(1, Double(image.size.height))
        let longest = Double(max(photo.analysis?.pixelWidth ?? 0, photo.analysis?.pixelHeight ?? 0, Int(max(width, height))))
        let ratio = width / height
        return ratio >= 1 ? (width: longest, height: longest / ratio) : (width: longest * ratio, height: longest)
    }
}

// MARK: - Fotos saindo

private struct Flights: View {
    let motion: ReviewMotion
    let folder: URL
    let thumbnails: URL
    let width: CGFloat

    var body: some View {
        ZStack {
            ForEach(motion.flights) { flight in
                FlyingPhoto(folder: folder, thumbnails: thumbnails, flight: flight, width: width)
            }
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
        let url = folder.file(flight.photoID)
        let image = PreviewCache.shared.cached(url) ?? ThumbnailCache.shared.image(for: thumbnails.file(flight.photoID + ".jpg"))
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            Image(systemName: flight.verdict == .keep ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 90))
                .foregroundStyle(Color.white, flight.verdict == .keep ? Color.green : Color.red)
                .opacity(gone ? 0 : 0.9)
        }
        .offset(x: gone ? flight.side * width * 1.1 : flight.startOffset)
        .rotationEffect(.degrees(gone ? Double(flight.side) * 16 : Double(flight.startOffset) / 45), anchor: .bottom)
        .opacity(gone ? 0 : 1)
        .onAppear {
            withAnimation(.easeIn(duration: 0.3)) { gone = true }
        }
    }
}
