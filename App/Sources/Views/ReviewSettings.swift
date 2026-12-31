import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Ajustes › Revisão: quanto a mão precisa andar para decidir uma foto, com um
/// lugar para experimentar na hora.
struct ReviewSettings: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Slider(
                    value: Binding(get: { Double(preferences.gestureSensitivity.rawValue) }, set: { preferences.gestureSensitivity = GestureSensitivity(rawValue: Int($0.rounded())) ?? .balanced }),
                    in: 1...Double(GestureSensitivity.allCases.count),
                    step: 1
                ) {
                    Text("Sensibilidade")
                } minimumValueLabel: {
                    Text("Firme").foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("Leve").foregroundStyle(.secondary)
                }
                Toggle(isOn: $preferences.decidesWithPointer) {
                    Text("Decidir só movendo o ponteiro")
                    Text("Sem clicar: levar o ponteiro para a direita mantém, para a esquerda rejeita.")
                }
                GestureTrial()
                    .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
            } header: {
                Text("Gestos")
            } footer: {
                Text("Firme: a mão anda mais antes de decidir. Leve: anda menos. Com dois dedos no trackpad, a foto só é decidida quando você solta. O app já conta com a velocidade do cursor deste Mac.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Uma foto para arrastar, deslizar com dois dedos ou levar com o ponteiro. É
/// o mesmo movimento da revisão, com a mesma medida.
private struct GestureTrial: View {
    @Environment(AppModel.self) private var model
    @Environment(Preferences.self) private var preferences
    @State private var motion = ReviewMotion()
    @State private var isInside = false
    @State private var monitor: Any?
    @State private var answer: Verdict?
    @State private var cards = 0

    /// A janela da revisão num MacBook Pro de 14": a mão anda aqui o mesmo que lá.
    private static let review = CGSize(width: 1512, height: 900)

    var body: some View {
        GeometryReader { proxy in
            let shift = (Self.review.width - proxy.size.width) / 2
            ZStack {
                ForEach(motion.flights) { flight in
                    LeavingCard(cover: cover, side: flight.side, start: flight.startOffset)
                }
                TrialCard(cover: cover, motion: motion)
                    .id(cards)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottom) { message }
            .contentShape(.rect)
            .onContinuousHover { phase in
                if case .active = phase { isInside = true } else { isInside = false }
                var phase = phase
                if case let .active(point) = phase { phase = .active(CGPoint(x: point.x + shift, y: point.y + Self.review.height / 2)) }
                motion.hover(phase, size: Self.review, decides: preferences.decidesWithPointer, onDecide: decide)
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { motion.drag($0.translation.width, width: Self.review.width) }
                    .onEnded { value in
                        if let verdict = motion.drop(value.translation.width, predicted: value.predictedEndTranslation.width, width: Self.review.width) { decide(verdict) }
                    }
            )
        }
        .frame(height: 172)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Área para experimentar os gestos")
        .onChange(of: preferences.gestureSensitivity, initial: true) { motion.sensitivity = preferences.gestureSensitivity }
        .onAppear {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                let used = MainActor.assumeIsolated { scroll(event) }
                return used ? nil : event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private var cover: URL? { model.shown.lazy.compactMap { model.cover(of: $0) }.first }

    private var message: some View {
        Text(answer.map { $0 == .keep ? "Mantida" : "Rejeitada" } ?? "Experimente: arraste, deslize dois dedos ou leve o ponteiro para um lado")
            .font(.subheadline)
            .foregroundStyle(answer == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(answer == .keep ? Color.keepFill : Color.rejectFill))
            .contentTransition(.opacity)
            .padding(.bottom, 9)
    }

    /// A folha continua rolando com os dedos para cima e para baixo fora daqui.
    private func scroll(_ event: NSEvent) -> Bool {
        guard isInside, event.hasPreciseScrollingDeltas else { return false }
        if let verdict = motion.scroll(event).verdict { decide(verdict) }
        return true
    }

    private func decide(_ verdict: Verdict) {
        motion.launch("trial", verdict: verdict)
        withAnimation(.smooth(duration: 0.25)) {
            answer = verdict
            cards += 1
        }
    }
}

/// A carta: uma foto sua (ou um desenho, se ainda não há nenhuma).
private struct TrialCard: View {
    let cover: URL?
    var motion: ReviewMotion?

    var body: some View {
        let progress = motion?.progress ?? 0
        Color.clear
            .frame(width: 162, height: 108)
            .overlay {
                if let cover {
                    ThumbnailImage(url: cover, contentMode: .fill)
                } else {
                    Rectangle().fill(Color.accentColor.gradient)
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.white)
                }
            }
            .overlay {
                Rectangle()
                    .fill(progress >= 0 ? Color.keepFill : Color.rejectFill)
                    .opacity(0.55 * min(1, abs(progress)))
            }
            .overlay {
                Image(systemName: progress >= 0 ? "checkmark" : "xmark")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
                    .opacity(max(0, abs(progress) - 0.3) / 0.7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .offset(x: motion?.offset ?? 0)
            .rotationEffect(.degrees(Double(motion?.offset ?? 0) / 30), anchor: .bottom)
            .padding(.bottom, 26)
    }
}

/// A carta decidida sai para o lado.
private struct LeavingCard: View {
    let cover: URL?
    let side: CGFloat
    let start: CGFloat
    @State private var hasLeft = false

    var body: some View {
        TrialCard(cover: cover)
            .offset(x: hasLeft ? side * 420 : start)
            .rotationEffect(.degrees(hasLeft ? side * 10 : 0))
            .opacity(hasLeft ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.35)) { hasLeft = true } }
    }
}
