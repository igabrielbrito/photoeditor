import AppKit
import Metal
import QuartzCore
import SwiftUI

/// Estado desejado do brilho (vem da tela de análise).
struct GlowState: Equatable {
    var active: Bool
    /// A análise terminou: as cores assentam e o brilho apaga.
    var settled: Bool
    /// Ritmo do trabalho (0–1): acelera o fluxo das cores.
    var tempo: Double
    /// Muda a cada acontecimento que merece uma ondulação.
    var pulses: Int
    var policy: GlowPolicy
}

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

    private let device = MTLCreateSystemDefaultDevice()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var displayLink: CADisplayLink?
    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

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
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setUp()
    }

    override func makeBackingLayer() -> CALayer {
        CAMetalLayer()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setUp() {
        guard let device, let layer = metalLayer else { return }
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        layer.wantsExtendedDynamicRangeContent = true
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.backgroundColor = NSColor.clear.cgColor
        queue = device.makeCommandQueue()

        guard let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "glow_vertex"),
              let fragment = library.makeFunction(name: "glow_fragment") else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
    }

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
        guard displayLink == nil, pipeline != nil, window != nil else { return }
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
        guard let layer = metalLayer else { return }
        let scale = window?.backingScaleFactor ?? 2
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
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
        guard let layer = metalLayer, let queue, let pipeline,
              layer.drawableSize.width > 1, let drawable = layer.nextDrawable(),
              let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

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
        uniforms[0] = Float(layer.drawableSize.width)
        uniforms[1] = Float(layer.drawableSize.height)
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

        encoder.setRenderPipelineState(pipeline)
        uniforms.withUnsafeBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    deinit {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    }
}
