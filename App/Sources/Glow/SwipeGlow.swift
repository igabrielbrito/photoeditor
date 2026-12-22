import AppKit
import QuartzCore
import SwiftUI

/// Brilho da revisão: acompanha o gesto (verde para a direita, vermelho para
/// a esquerda) e, a cada decisão, uma onda atravessa a borda da janela.
struct SwipeGlowState: Equatable {
    /// Avanço do gesto (−1 rejeitar … 0 … 1 manter).
    var progress: Double
    /// Muda a cada decisão.
    var flashes: Int
    /// A última decisão foi manter?
    var flashKeep: Bool
    var hdr: Bool
    var headroomFactor: Double
    var frameRate: Int
}

struct SwipeGlow: NSViewRepresentable {
    var state: SwipeGlowState

    func makeNSView(context: Context) -> SwipeGlowView { SwipeGlowView() }
    func updateNSView(_ view: SwipeGlowView, context: Context) { view.update(state) }
    static func dismantleNSView(_ view: SwipeGlowView, coordinator: ()) { view.stop() }
}

final class SwipeGlowView: NSView {
    private let surface = GlowSurface(.review)
    private var displayLink: CADisplayLink?

    private var state = SwipeGlowState(progress: 0, flashes: 0, flashKeep: true, hdr: false, headroomFactor: 1, frameRate: 60)
    private var shown: Double = 0
    private var direction: Double = 1
    private var waveStart: CFTimeInterval?
    private var waveDirection: Double = 1
    private var lastTime: CFTimeInterval = 0
    private static let waveDuration: Double = 0.6

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override func makeBackingLayer() -> CALayer { surface?.layer ?? CALayer() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ newState: SwipeGlowState) {
        if newState.flashes != state.flashes {
            waveStart = CACurrentMediaTime()
            waveDirection = newState.flashKeep ? 1 : -1
            // A luz do gesto vira a onda.
            shown = 0
        }
        state = newState
        if abs(newState.progress) > 0.001 || waveStart != nil { start() }
    }

    private func start() {
        guard displayLink == nil, surface != nil, window != nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        let fps = Float(max(60, state.frameRate))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: fps, preferred: fps)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTime = CACurrentMediaTime()
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }

    override func layout() {
        super.layout()
        surface?.fit(bounds.size, scale: window?.backingScaleFactor ?? 2)
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTime, 0.1)
        lastTime = now
        // O brilho segue o gesto de perto (sem atraso perceptível).
        let target = abs(state.progress)
        if state.progress != 0 { direction = state.progress > 0 ? 1 : -1 }
        shown += (target - shown) * min(1, dt * (target > shown ? 28 : 12))
        var wave: Double = -1
        if let waveStart {
            wave = (now - waveStart) / Self.waveDuration
            if wave >= 1 {
                self.waveStart = nil
                wave = -1
            }
        }
        render(wave: wave)
        if shown < 0.002 && target == 0 && waveStart == nil {
            shown = 0
            render(wave: -1)
            stop()
        }
    }

    private func render(wave: Double) {
        let scale = Float(window?.backingScaleFactor ?? 2)
        var headroom: Float = 1.4
        if state.hdr, let screen = window?.screen {
            let available = Float(screen.maximumExtendedDynamicRangeColorComponentValue)
            let potential = Float(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
            let usable = max(available, min(potential, 3))
            headroom = max(1.4, 1 + (usable - 1) * Float(state.headroomFactor))
        }
        surface?.draw([
            0, 0, headroom,
            16 * scale, 150 * scale, 3 * scale,
            Float(min(1, shown)), Float(direction), Float(wave), Float(waveDirection)
        ])
    }
}
