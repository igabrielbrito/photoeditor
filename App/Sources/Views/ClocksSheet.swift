import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// "Acertar Relógios": as fotos de duas câmeras lado a lado. Você acha o mesmo
/// momento nas duas (ou aceita o que o app achou), e todas as fotos da outra
/// câmera vão para a hora certa. A hora gravada nos arquivos não muda.
struct ClocksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ImportSession

    @State private var bench: ClockBench?
    /// O dia com os relógios como estão aqui.
    @State private var timeline: EventTimeline?
    /// O que o app achou para cada câmera.
    @State private var findings: [String: Finding] = [:]
    @State private var laneWidth = 1.0
    @FocusState private var focus: Side?

    private enum Side: Hashable { case reference, other }

    private enum Finding: Equatable {
        case searching
        case nothing
        case found(ClockMatcher.Suggestion)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Acertar Relógios")
                        .font(.title2.weight(.semibold))
                    Text("Com as câmeras na mesma hora, as fotos ficam na ordem em que aconteceram. A hora gravada nos arquivos não muda.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let bench {
                    finding(bench)
                    HStack(alignment: .top, spacing: 18) {
                        side(.reference, bench)
                        side(.other, bench)
                    }
                    // As fotos ficam com toda a altura que sobrar.
                    .layoutPriority(1)
                    if let timeline { lanes(bench, timeline) }
                    Spacer(minLength: 0)
                    difference(bench)
                } else {
                    ContentUnavailableView("Só uma câmera", systemImage: "camera", description: Text("Este evento tem fotos de uma câmera só."))
                }
            }
            .padding(20)
            footer
        }
        .frame(width: 880, height: ScreenRoom.sheet(750))
        .onAppear {
            if bench == nil { bench = ClockBench(session) }
            focus = .other
        }
        .onChange(of: bench?.clocks, initial: true) { measure() }
        .task(id: bench.map { $0.reference + "|" + $0.other }) { await search() }
    }

    private var footer: some View {
        HStack {
            Button("Voltar à Hora das Câmeras") { bench?.reset() }
                .disabled(bench?.clocks.isEmpty ?? true)
            Spacer()
            Button("Cancelar", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Acertar") {
                if let bench { model.setClocks(bench.clocks, in: session.id) }
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(bench == nil || bench?.clocks == session.clocks)
        }
        .sheetFooter()
    }

    private func measure() {
        guard let bench else { return }
        var event = session
        event.setClocks(bench.clocks)
        timeline = EventTimeline(event.photos)
    }

    private func search() async {
        guard let bench else { return }
        let key = bench.reference + "|" + bench.other
        guard findings[key] == nil else { return }
        findings[key] = .searching
        let suggestion = await model.suggestClock(for: bench.other, reference: bench.reference, in: session.id)
        findings[key] = suggestion.map(Finding.found) ?? .nothing
        // Já abre na melhor dupla: é só conferir.
        if let suggestion, let pair = suggestion.pairs.first, self.bench?.clocks == session.clocks { self.bench?.select(pair) }
    }

    private func name(_ key: String, _ bench: ClockBench) -> String {
        bench.cameras.first { $0.id == key }.map { model.photographer($0.identity, in: session) } ?? ""
    }

    // MARK: - O que o app achou

    @ViewBuilder
    private func finding(_ bench: ClockBench) -> some View {
        let finding = findings[bench.reference + "|" + bench.other] ?? .searching
        HStack(spacing: 12) {
            switch finding {
            case .searching:
                ProgressView().controlSize(.small).frame(width: 22)
                Text("Procurando fotos quase iguais nas duas câmeras…")
                Spacer(minLength: 0)
            case .nothing:
                Image(systemName: "eye").foregroundStyle(.tint).frame(width: 22)
                Text("Ache um momento que as duas pegaram (uma entrada, um abraço, uma luz que mudou) e clique em “É o Mesmo Momento”.")
                Spacer(minLength: 0)
            case let .found(suggestion):
                Image(systemName: "sparkles").foregroundStyle(.tint).frame(width: 22)
                if abs(bench.difference - suggestion.offset) < 0.5 {
                    Text("As duas estão na mesma hora, pelas fotos quase iguais. Confira em outro momento, se quiser.")
                } else {
                    Text("Pelas fotos quase iguais, o relógio de \(name(bench.other, bench)) está \(Format.unbroken(Format.clock(suggestion.offset))).")
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    ForEach(suggestion.pairs.prefix(3)) { pair in
                        Button { self.bench?.select(pair) } label: { PairThumbnail(folder: model.place.thumbnails(for: session.id), pair: pair) }
                            .buttonStyle(.plain)
                            .help("Ver estas duas fotos lado a lado")
                    }
                }
                Button("Usar") {
                    self.bench?.set(difference: suggestion.offset)
                    if let pair = suggestion.pairs.first { self.bench?.select(pair) }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(abs(bench.difference - suggestion.offset) < 0.5)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Uma câmera

    private func side(_ side: Side, _ bench: ClockBench) -> some View {
        let isReference = side == .reference
        let shots = isReference ? bench.referenceShots : bench.otherShots, index = isReference ? bench.referenceIndex : bench.otherIndex
        let shot = shots[index]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    cameraPicker(side, bench)
                    Text(isReference ? tr("Hora certa") : (bench.difference == 0 ? tr("Como a câmera gravou") : Format.sentenceStart(Format.clock(bench.difference))))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(Format.exactTime(isReference ? bench.referenceTime : bench.otherTime))
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            BenchPhoto(thumbnail: model.place.thumbnails(for: session.id).file(shot.id + ".jpg"), file: session.folderURL.file(shot.id))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.tint, lineWidth: 2.5)
                        .opacity(focus == side ? 1 : 0)
                }
                .overlay(alignment: .leading) { step(-1, side) }
                .overlay(alignment: .trailing) { step(1, side) }
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: side)
                .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                    move(press.key == .leftArrow ? -1 : 1, side)
                    return .handled
                }
                .onTapGesture { focus = side }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(name(isReference ? bench.reference : bench.other, bench)), \(Format.exactTime(isReference ? bench.referenceTime : bench.otherTime))")
            Neighbors(folder: model.place.thumbnails(for: session.id), shots: shots, index: index) { select($0, side) }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func cameraPicker(_ side: Side, _ bench: ClockBench) -> some View {
        let current = side == .reference ? bench.reference : bench.other
        let choices = bench.cameras.filter { side == .reference || $0.id != bench.reference }
        if choices.count > 1 {
            Menu {
                ForEach(choices) { camera in
                    Button {
                        if side == .reference { self.bench?.choose(reference: camera.id) } else { self.bench?.choose(other: camera.id) }
                    } label: {
                        if camera.id == current { Label(name(camera.id, bench), systemImage: "checkmark") } else { Text(name(camera.id, bench)) }
                    }
                }
            } label: {
                Text(name(current, bench)).font(.headline)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help(side == .reference ? "Escolher a câmera que está com a hora certa" : "Escolher a câmera para acertar")
        } else {
            Text(name(current, bench)).font(.headline)
        }
    }

    private func step(_ offset: Int, _ side: Side) -> some View {
        Button(offset < 0 ? "Foto anterior" : "Próxima foto", systemImage: offset < 0 ? "chevron.left" : "chevron.right") {
            focus = side
            move(offset, side)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .buttonRepeatBehavior(.enabled)
        .padding(8)
    }

    private func move(_ offset: Int, _ side: Side) {
        guard let bench else { return }
        select((side == .reference ? bench.referenceIndex : bench.otherIndex) + offset, side)
    }

    private func select(_ index: Int, _ side: Side) {
        if side == .reference { bench?.selectReference(index) } else { bench?.selectOther(index) }
    }

    // MARK: - Linhas do tempo

    /// As duas linhas do tempo, uma debaixo da outra: com os relógios certos,
    /// os momentos ficam alinhados.
    private func lanes(_ bench: ClockBench, _ timeline: EventTimeline) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            lane(.reference, bench, timeline)
            lane(.other, bench, timeline)
            TimelineHours(axis: timeline.axis)
                .equatable()
                .frame(height: 13)
        }
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { laneWidth = max(1, $0) }
        .animation(.smooth(duration: 0.25), value: timeline.axis)
    }

    private func lane(_ side: Side, _ bench: ClockBench, _ timeline: EventTimeline) -> some View {
        let key = side == .reference ? bench.reference : bench.other
        let time = side == .reference ? bench.referenceTime : bench.otherTime
        return VStack(alignment: .leading, spacing: 2) {
            Text(name(key, bench))
                .font(.caption2)
                .foregroundStyle(.secondary)
            TimelineBars(timeline: timeline, camera: timeline.cameras.firstIndex(of: key) ?? 0)
                .equatable()
                .frame(height: 24)
                .overlay {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.primary)
                            .frame(width: 2, height: proxy.size.height + 4)
                            .position(x: proxy.size.width * CGFloat(timeline.axis.position(of: time)), y: proxy.size.height / 2)
                    }
                    .allowsHitTesting(false)
                }
                .overlay { TimelineTouch { touch($0, key, side, timeline) } }
        }
        .accessibilityHidden(true)
    }

    private func touch(_ event: TimelineTouch.Event, _ key: String, _ side: Side, _ timeline: EventTimeline) {
        switch event {
        case let .press(x), let .drag(x):
            focus = side
            let place = min(1, max(0, x / laneWidth))
            if let index = bench?.nearest(to: timeline.axis.date(at: place), in: key) { select(index, side) }
        case .hover, .click, .scroll: break
        }
    }

    // MARK: - Diferença

    private func difference(_ bench: ClockBench) -> some View {
        HStack(spacing: 10) {
            Text("Ajuste fino")
                .foregroundStyle(.secondary)
            Stepper {
                Text(Format.clock(bench.difference))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            } onIncrement: {
                self.bench?.nudge(by: 1)
            } onDecrement: {
                self.bench?.nudge(by: -1)
            }
            .help("As fotos desta câmera andam 1 segundo de cada vez")
            Spacer()
            Button("É o Mesmo Momento", systemImage: bench.isSameMoment ? "checkmark" : "link") {
                withAnimation(.smooth(duration: 0.25)) { self.bench?.match() }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(bench.isSameMoment)
            .help("As duas fotos são do mesmo instante: o app acerta as outras por elas")
        }
    }
}

/// Uma foto grande: primeiro a miniatura e, parada nela, a imagem de verdade.
private struct BenchPhoto: View {
    let thumbnail: URL
    let file: URL
    @State private var image: NSImage?

    var body: some View {
        // Numa tela baixa, ela encolhe só na altura.
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 90, maxHeight: 274)
            .overlay {
                ZStack {
                    Rectangle().fill(.black.opacity(0.85))
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: thumbnail) {
                if let small = await ThumbnailCache.shared.load(thumbnail), !Task.isCancelled { image = small }
                // Passando depressa, a miniatura basta.
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, let large = await PreviewCache.shared.load(file), !Task.isCancelled else { return }
                image = large
            }
    }
}

/// As fotos em volta, para achar o instante certo de uma sequência.
private struct Neighbors: View {
    let folder: URL
    let shots: [ClockBench.Shot]
    let index: Int
    let select: (Int) -> Void

    private static let count = 7

    var body: some View {
        let first = min(max(0, index - Self.count / 2), max(0, shots.count - Self.count))
        HStack(spacing: 4) {
            ForEach(first..<min(shots.count, first + Self.count), id: \.self) { place in
                Color.clear
                    .aspectRatio(3 / 2, contentMode: .fit)
                    .overlay { ThumbnailImage(url: folder.file(shots[place].id + ".jpg"), contentMode: .fill) }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .opacity(place == index ? 1 : 0.6)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(.tint, lineWidth: 2)
                            .opacity(place == index ? 1 : 0)
                    }
                    .onTapGesture { select(place) }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Duas fotos quase iguais, uma de cada câmera.
private struct PairThumbnail: View {
    let folder: URL
    let pair: ClockMatcher.Pair

    var body: some View {
        HStack(spacing: 1) {
            ForEach([pair.reference, pair.other], id: \.self) { id in
                ThumbnailImage(url: folder.file(id + ".jpg"), contentMode: .fill)
                    .frame(width: 45, height: 30)
                    .clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(.rect)
    }
}
