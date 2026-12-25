import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// A linha do tempo em cima das fotos, quando elas são de horas diferentes.
struct EventTimelineBar: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let screen: EventScreen

    /// Com menos fotos que isto, a grade já mostra o dia inteiro.
    private static let minimumPhotos = 12

    var body: some View {
        if model.preferences.showsTimeline, session.isLoaded,
           let timeline = EventTimeline(session.photos, isShown: screen.filter.matches), timeline.photos.count >= Self.minimumPhotos {
            EventTimelineView(session: session, timeline: timeline, screen: screen)
        }
    }
}

/// O dia do evento numa linha só, em cima das fotos: uma barra por momento, na
/// cor de destaque as mantidas e em cinza as rejeitadas, mais fortes conforme
/// você revisa. A lente mostra a parte à vista.
///
/// Passar o mouse mostra as fotos; clicar, arrastar ou rolar em cima dela leva
/// a grade para outra hora.
private struct EventTimelineView: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let timeline: EventTimeline
    let screen: EventScreen

    @AppStorage("timelineLanes") private var showsLanes = false
    @State private var cursor = TimelineCursor()
    @State private var width = 0.0

    private var hasLanes: Bool { timeline.cameras.count > 1 }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            track
            if hasLanes { lanesButton }
        }
        .padding(.leading, 20)
        .padding(.trailing, hasLanes ? 14 : 20)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .animation(.smooth(duration: 0.25), value: showsLanes)
    }

    private var track: some View {
        VStack(spacing: 3) {
            Group {
                if showsLanes, hasLanes {
                    TimelineLanes(timeline: timeline, names: names)
                } else {
                    TimelineBars(timeline: timeline)
                        .equatable()
                        .frame(height: 40)
                }
            }
            .overlay { TimelineGuides(timeline: timeline, scroll: screen.scroll, cursor: cursor) }
            TimelineHours(axis: timeline.axis)
                .equatable()
                .frame(height: 13)
        }
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
        .overlay { TimelineTouch(send: touch) }
        .overlay(alignment: .bottomLeading) {
            TimelineCardHolder(timeline: timeline, cursor: cursor, width: width, thumbnails: model.place.thumbnails(for: session.id), names: hasLanes ? names : [])
        }
        #if DEMO
        .task {
            guard let place = Demo.timelinePlace else { return }
            // Só depois de a grade saber o tamanho dela.
            try? await Task.sleep(for: .seconds(1.2))
            go(to: place)
            cursor.move(to: place)
        }
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Linha do tempo")
        .accessibilityValue(spokenPlace)
        .accessibilityAdjustableAction { direction in
            let shown = screen.scroll.visible, page = max(1, shown.upperBound - shown.lowerBound)
            let middle = (shown.lowerBound + shown.upperBound) / 2
            screen.scroll.center(middle + (direction == .increment ? page : -page))
        }
    }

    private var lanesButton: some View {
        Button {
            showsLanes.toggle()
        } label: {
            Label(showsLanes ? "Juntar os Fotógrafos" : "Separar por Fotógrafo", systemImage: "chevron.down")
                .labelStyle(.iconOnly)
                .font(.caption.weight(.semibold))
                .rotationEffect(.degrees(showsLanes ? 180 : 0))
                .frame(width: 22, height: 22)
                .contentShape(.circle)
        }
        .buttonStyle(.borderless)
        .padding(.top, 9)
        .help(showsLanes ? "Juntar todos numa linha" : "Uma linha para cada fotógrafo")
    }

    /// O nome de quem fotografou com cada câmera, na ordem da linha do tempo.
    private var names: [String] {
        timeline.cameras.map { key in
            session.summary.cameras.first { $0.id == key }.map { model.photographer($0.identity, in: session) } ?? tr("Câmera sem nome")
        }
    }

    /// "das 20:31 às 20:40"
    private var spokenPlace: String {
        let shown = screen.scroll.visible, axis = timeline.axis
        let from = axis.date(at: timeline.position(ofShown: shown.lowerBound)), to = axis.date(at: timeline.position(ofShown: shown.upperBound))
        return tr("das \(Format.time(from)) às \(Format.time(to))")
    }

    // MARK: - Mouse e trackpad

    private func touch(_ event: TimelineTouch.Event) {
        guard width > 0 else { return }
        let scroll = screen.scroll
        switch event {
        case let .hover(x):
            cursor.hover(x.map { $0 / width })
        case let .press(x):
            let lens = TimelineGuides.lens(timeline, visible: scroll.visible, width: width)
            // Pegar a lente pela borda não faz ela pular para o ponteiro.
            let isInside = lens.map { x >= $0.x && x <= $0.x + $0.width } ?? false
            cursor.grab = isInside ? lens.map { x - ($0.x + $0.width / 2) } ?? 0 : 0
            cursor.move(to: x / width)
            if !isInside { go(to: x / width) }
        case let .drag(x):
            cursor.move(to: x / width)
            go(to: (x - cursor.grab) / width)
        case let .click(x):
            // Clicar numa foto também a escolhe.
            if let photo = timeline.photo(at: x / width) { screen.selection.select(photo.id) }
        case let .scroll(delta, time):
            let shown = scroll.visible
            let middle = timeline.position(ofShown: (shown.lowerBound + shown.upperBound) / 2)
            let place = cursor.travel.scroll(delta, from: middle, width: width, content: scroll.window.content, at: time)
            cursor.move(to: place)
            go(to: place)
        }
    }

    private func go(to position: Double) {
        screen.scroll.center(timeline.shownIndex(at: min(1, max(0, position))))
    }
}

/// Onde está o ponteiro na linha do tempo. Só o cartão e a linha fina olham
/// para ele: mexer o mouse não refaz as barras.
@MainActor @Observable
final class TimelineCursor {
    /// De 0 a 1 (nil = o mouse não está nela).
    private(set) var place: Double?
    /// Onde a lente foi pega, a partir do meio dela.
    @ObservationIgnored var grab = 0.0
    @ObservationIgnored var travel = TimelineTravel()
    @ObservationIgnored private var showing: Task<Void, Never>?

    /// O cartão espera um instante: quem só passa pela linha do tempo a caminho
    /// da barra de ferramentas não vê nada piscar.
    func hover(_ position: Double?) {
        guard let position else {
            showing?.cancel()
            showing = nil
            place = nil
            return
        }
        guard place == nil else {
            place = position
            return
        }
        showing?.cancel()
        showing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            self?.place = position
        }
    }

    /// Arrastando ou rolando: mostra na hora.
    func move(to position: Double) {
        showing?.cancel()
        place = min(1, max(0, position))
    }
}

// MARK: - Barras

/// As barras de todas as câmeras ou de uma só.
struct TimelineBars: View, Equatable {
    let timeline: EventTimeline
    var camera: Int?
    @Environment(\.appearsActive) private var appearsActive

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.camera == b.camera && a.timeline == b.timeline
    }

    static let barWidth = 3.0
    private static let gap = 2.0

    var body: some View {
        let kept = appearsActive ? Color.accentColor : Color.secondary
        Canvas { context, size in
            let count = Int((Double(size.width) + Self.gap) / (Self.barWidth + Self.gap))
            guard count > 0 else { return }
            let bars = timeline.bars(count, camera: camera)
            // Com uma linha para cada fotógrafo, todas usam a mesma medida.
            let peak = EventTimeline.peak(camera == nil ? bars : timeline.bars(count))
            let step = (Double(size.width) + Self.gap) / Double(count)
            for (index, bar) in bars.enumerated() where bar.total > 0 {
                let x = (Double(index) * step).rounded()
                let height = max(3, EventTimeline.height(bar.total, peak: peak) * Double(size.height))
                let shape = { (height: Double) in
                    Path(roundedRect: CGRect(x: x, y: Double(size.height) - height, width: Self.barWidth, height: height), cornerRadius: Self.barWidth / 2)
                }
                context.opacity = (0.45 + 0.55 * bar.reviewedPart) * (bar.shown == 0 ? 0.35 : 1)
                context.fill(shape(height), with: .color(.secondary.opacity(0.45)))
                if bar.kept > 0 {
                    context.fill(shape(max(3, height * Double(bar.kept) / Double(bar.total))), with: .color(kept))
                }
            }
            // As pausas que encolheram: três pontinhos.
            context.opacity = 0.5
            for pause in timeline.axis.pauses {
                for dot in -1...1 {
                    let x = pause * Double(size.width) + Double(dot) * 4
                    context.fill(Path(ellipseIn: CGRect(x: x - 0.75, y: Double(size.height) - 2.5, width: 1.5, height: 1.5)), with: .color(.secondary))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Uma linha para cada fotógrafo: dá para ver quem estava fotografando em cada
/// momento.
struct TimelineLanes: View {
    let timeline: EventTimeline
    /// Os nomes, na ordem de `timeline.cameras`.
    let names: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    TimelineBars(timeline: timeline, camera: index)
                        .equatable()
                        .frame(height: 20)
                }
            }
        }
    }
}

/// As horas, redondas e sem se encostar.
struct TimelineHours: View, Equatable {
    let axis: TimelineAxis

    var body: some View {
        Canvas { context, size in
            guard size.width > 0 else { return }
            for mark in axis.marks(spacing: 64 / Double(size.width)) {
                let text = Text(mark.startsDay ? Format.weekdayAndTime(mark.date) : Format.time(mark.date))
                    .font(.caption2.weight(mark.startsDay ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                let label = context.resolve(text)
                let half = label.measure(in: size).width / 2
                // As das pontas ficam inteiras.
                let x = min(size.width - half, max(half, CGFloat(mark.position) * size.width))
                context.draw(label, at: CGPoint(x: x, y: size.height / 2))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Lente

/// A lente (a parte à vista) e a linha fina debaixo do ponteiro.
struct TimelineGuides: View {
    let timeline: EventTimeline
    let scroll: GridScroll
    let cursor: TimelineCursor

    /// nil = a grade mostra o evento inteiro.
    static func lens(_ timeline: EventTimeline, visible: ClosedRange<Double>, width: Double) -> (x: Double, width: Double)? {
        let last = Double(timeline.shownCount)
        guard last > 1, visible.upperBound > visible.lowerBound, visible.lowerBound > 0.01 || visible.upperBound < last - 0.01 else { return nil }
        // A borda direita é a última foto à vista, e não a primeira de fora.
        let from = timeline.position(ofShown: visible.lowerBound), to = timeline.position(ofShown: max(visible.lowerBound, visible.upperBound - 1))
        return TimelineLens.frame(from: from, to: to, width: width, minimum: 24)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if let place = cursor.place {
                Capsule()
                    .fill(.primary.opacity(0.55))
                    .frame(width: 1.5, height: size.height + 4)
                    .position(x: CGFloat(place) * size.width, y: size.height / 2)
            }
            if let lens = Self.lens(timeline, visible: scroll.visible, width: Double(size.width)) {
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                // Sem vidro: ele tapa as barras, e é por elas que a lente serve.
                shape
                    .fill(.primary.opacity(0.06))
                    .strokeBorder(.primary.opacity(0.32), lineWidth: 1.5)
                    .frame(width: lens.width, height: size.height + 10)
                    .position(x: lens.x + lens.width / 2, y: size.height / 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Cartão

/// Mostra o cartão da foto debaixo do ponteiro.
private struct TimelineCardHolder: View {
    let timeline: EventTimeline
    let cursor: TimelineCursor
    let width: Double
    let thumbnails: URL
    /// Os nomes, com mais de um fotógrafo.
    let names: [String]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let place = cursor.place, let photo = timeline.photo(at: place) {
                TimelineCard(photo: photo, thumbnail: thumbnails.file(photo.id + ".jpg"), name: names.indices.contains(photo.camera) ? names[photo.camera] : nil)
                    .offset(x: min(max(0, width - TimelineCard.width), max(0, place * width - TimelineCard.width / 2)))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
        }
        // Debaixo da linha do tempo, por cima das fotos.
        .frame(width: max(1, width), height: 0, alignment: .topLeading)
        .offset(y: 8)
        .animation(.easeOut(duration: 0.14), value: cursor.place == nil)
        .allowsHitTesting(false)
    }
}

/// A foto daquela hora: a imagem, a hora e quem fotografou.
private struct TimelineCard: View {
    let photo: EventTimeline.Photo
    let thumbnail: URL
    let name: String?
    /// A anterior continua até a nova abrir: andar pela linha não pisca.
    @State private var image: NSImage?

    static let width = 188.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(.fill.tertiary)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: Self.width - 16, height: (Self.width - 16) * 2 / 3)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(alignment: .topLeading) {
                if !photo.isKept { PhotoBadge(symbol: "xmark", foreground: .white, background: .rejectFill) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.exactTime(photo.date))
                    .fontWeight(.medium)
                    .monospacedDigit()
                if let name {
                    Spacer(minLength: 0)
                    Text(name)
                        .foregroundStyle(.secondary)
                        .truncationMode(.tail)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.bottom, 1)
        }
        .padding(8)
        .frame(width: Self.width)
        .glassEffect(.regular, in: .rect(cornerRadius: 19))
        .task(id: thumbnail) {
            if let cached = ThumbnailCache.shared.image(for: thumbnail) {
                image = cached
                return
            }
            // Passando depressa, não vale abrir todas as fotos do caminho.
            try? await Task.sleep(for: .milliseconds(12))
            guard !Task.isCancelled, let loaded = await ThumbnailCache.shared.load(thumbnail), !Task.isCancelled else { return }
            image = loaded
        }
    }
}

// MARK: - Toque

/// O que o mouse e o trackpad fazem em cima da linha do tempo. É do AppKit
/// porque o SwiftUI não conta a rolagem fora de uma área que rola.
struct TimelineTouch: NSViewRepresentable {
    /// As posições são em pontos, a partir da esquerda.
    enum Event {
        /// nil = o ponteiro saiu.
        case hover(Double?)
        case press(Double)
        case drag(Double)
        /// Soltou sem arrastar.
        case click(Double)
        /// Quanto rolar (positivo = mais tarde), e quando.
        case scroll(Double, time: Double)
    }

    let send: (Event) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) { view.send = send }

    final class Surface: NSView {
        var send: (Event) -> Void = { _ in }
        private var pressed: Double?
        private var isDragging = false

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        private func place(_ event: NSEvent) -> Double { Double(convert(event.locationInWindow, from: nil).x) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { send(.hover(place(event))) }
        override func mouseMoved(with event: NSEvent) { send(.hover(place(event))) }
        override func mouseExited(with event: NSEvent) { if pressed == nil { send(.hover(nil)) } }

        override func mouseDown(with event: NSEvent) {
            let x = place(event)
            pressed = x
            isDragging = false
            send(.press(x))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let pressed else { return }
            let x = place(event)
            if abs(x - pressed) > 3 { isDragging = true }
            if isDragging { send(.drag(x)) }
        }

        override func mouseUp(with event: NSEvent) {
            guard pressed != nil else { return }
            pressed = nil
            // Com a grade ocupada, os últimos movimentos podem não chegar: vale
            // onde o botão foi solto.
            send(isDragging ? .drag(place(event)) : .click(place(event)))
            // Soltou longe dela: o cartão some.
            if !bounds.contains(convert(event.locationInWindow, from: nil)) { send(.hover(nil)) }
        }

        override func scrollWheel(with event: NSEvent) {
            let dx = Double(event.scrollingDeltaX), dy = Double(event.scrollingDeltaY)
            // Para o lado ou para baixo: vale o maior dos dois.
            let delta = abs(dx) > abs(dy) ? dx : dy
            guard delta != 0 else { return }
            // Uma roda comum conta linhas, e não pontos.
            send(.scroll(-delta * (event.hasPreciseScrollingDeltas ? 1 : 16), time: event.timestamp))
        }
    }
}
