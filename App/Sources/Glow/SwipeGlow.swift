import AppKit
import Metal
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
    private let device = MTLCreateSystemDefaultDevice()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var displayLink: CADisplayLink?
    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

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
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setUp()
    }

    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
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
              let fragment = library.makeFunction(name: "swipe_fragment") else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
    }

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
        guard displayLink == nil, pipeline != nil, window != nil else { return }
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
        guard let layer = metalLayer else { return }
        let scale = window?.backingScaleFactor ?? 2
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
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
        var headroom: Float = 1.4
        if state.hdr, let screen = window?.screen {
            let available = Float(screen.maximumExtendedDynamicRangeColorComponentValue)
            let potential = Float(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
            let usable = max(available, min(potential, 3))
            headroom = max(1.4, 1 + (usable - 1) * Float(state.headroomFactor))
        }
        var uniforms: [Float] = [
            Float(layer.drawableSize.width), Float(layer.drawableSize.height), headroom,
            16 * scale, 150 * scale, 3 * scale,
            Float(min(1, shown)), Float(direction), Float(wave), Float(waveDirection)
        ]
        encoder.setRenderPipelineState(pipeline)
        uniforms.withUnsafeMutableBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}
