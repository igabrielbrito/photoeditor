import AppKit
import PhotoEditorModel
import QuartzCore
import SwiftUI

/// Brilho HDR (EDR) em volta da janela, desenhado em Metal.
struct EDRGlow: NSViewRepresentable {
    var state: GlowState

    func makeNSView(context: Context) -> EDRGlowView {
        EDRGlowView()
    }

    func updateNSView(_ view: EDRGlowView, context: Context) {
        view.update(state)
    }

    static func dismantleNSView(_ view: EDRGlowView, coordinator: ()) {
        view.stop()
    }
}

final class EDRGlowView: NSView {
    private struct Ripple {
        var position: Float
        var start: CFTimeInterval
        var strength: Float
    }

    private let surface = GlowSurface(.analysis)
    private var displayLink: CADisplayLink?

    private var state = GlowState(active: false, settled: false, tempo: 0, pulses: 0, policy: .disabled)
    private var startTime: CFTimeInterval = 0
    private var lastTime: CFTimeInterval = 0
    private var phase: Double = 0
    private var speed: Double = 0.4
    private var intensity: Double = 0
    private var entry: Double = 0
    private var settle: Double = 0
    private var ripples: [Ripple] = []
    private var lastPulses = 0
    private var occlusionObserver: NSObjectProtocol?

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

    // MARK: - Estado

    func update(_ newState: GlowState) {
        let wasActive = state.active
        // Voltou a trabalhar enquanto assentava: o próximo fim assenta de novo.
        if state.settled && !newState.settled { settle = 0 }
        state = newState
        if newState.pulses > lastPulses {
            for _ in 0..<min(newState.pulses - lastPulses, 3) { addRipple() }
        }
        lastPulses = newState.pulses
        if newState.active && newState.policy.enabled {
            if !wasActive {
                entry = 0
                settle = 0
                startTime = CACurrentMediaTime()
            }
            start()
        }
        applyFrameRate()
    }

    private func addRipple() {
        guard state.policy.motion >= 0.5 else { return }
        ripples.append(Ripple(position: Float.random(in: 0..<1), start: CACurrentMediaTime(), strength: Float.random(in: 0.6...1)))
        if ripples.count > 8 { ripples.removeFirst(ripples.count - 8) }
    }

    // MARK: - Ciclo de quadros

    private func start() {
        guard displayLink == nil, surface != nil, window != nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTime = CACurrentMediaTime()
        applyFrameRate()
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func applyFrameRate() {
        guard let displayLink else { return }
        let fps = Float(max(30, state.policy.frameRate))
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, fps), maximum: fps, preferred: fps)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        guard let window else {
            stop()
            return
        }
        // Pausa quando a janela está escondida ou minimizada; continua se estiver visível
        // (mesmo com outro app em foco).
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.window?.occlusionState.contains(.visible) == true {
                    if self.state.active || self.intensity > 0.001 { self.start() }
                } else {
                    self.stop()
                }
            }
        }
        if state.active { start() }
    }

    override func layout() {
        super.layout()
        surface?.fit(bounds.size, scale: window?.backingScaleFactor ?? 2)
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTime, 0.1)
        lastTime = now
        let motion = state.policy.motion

        // Entrada, assentamento e intensidade com transições suaves.
        let active = state.active && state.policy.enabled
        entry = min(1, entry + dt / 1.1)
        if state.settled { settle = min(1, settle + dt / 1.2) }
        let target: Double = active ? (state.settled ? (settle >= 1 ? 0 : 1) : 1) : 0
        let fadeTime = target > intensity ? 0.9 : (state.settled ? 1.4 : 0.6)
        intensity += (target - intensity) * min(1, dt / fadeTime * 3)

        // Velocidade do fluxo segue o ritmo do trabalho; no fim, desacelera.
        let targetSpeed = (0.35 + 1.1 * state.tempo) * motion * (state.settled ? 0.25 : 1)
        speed += (targetSpeed - speed) * min(1, dt * 1.5)
        phase += dt * speed

        ripples.removeAll { now - $0.start > 3.5 }

        if !active && intensity < 0.002 {
            intensity = 0
            render(time: now - startTime)
            stop()
            return
        }
        render(time: now - startTime)
    }

    private func render(time: Double) {
        let scale = Float(window?.backingScaleFactor ?? 2)
        var headroom: Float = 1
        if state.policy.hdr, let screen = window?.screen {
            let available = Float(screen.maximumExtendedDynamicRangeColorComponentValue)
            let potential = Float(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
            // Pede um pouco além do disponível para o macOS subir o brilho da tela.
            let usable = max(available, min(potential, 3))
            headroom = max(1, 1 + (usable - 1) * Float(state.policy.headroomFactor))
        }

        var uniforms = [Float](repeating: 0, count: 12 + 8 * 4)
        uniforms[2] = Float(time)
        uniforms[3] = Float(phase)
        uniforms[4] = Float(intensity)
        uniforms[5] = headroom
        uniforms[6] = 16 * scale
        uniforms[7] = 110 * scale
        uniforms[8] = 2.6 * scale
        uniforms[9] = Float(settle)
        uniforms[10] = Float(entry)
        let now = CACurrentMediaTime()
        uniforms[11] = Float(ripples.count)
        for (index, ripple) in ripples.prefix(8).enumerated() {
            uniforms[12 + index * 4] = ripple.position
            uniforms[13 + index * 4] = Float(now - ripple.start)
            uniforms[14 + index * 4] = ripple.strength
        }

        surface?.draw(uniforms)
    }

    deinit {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    }
}
