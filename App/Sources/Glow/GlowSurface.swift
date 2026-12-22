import AppKit
import Metal
import QuartzCore

/// Onde o brilho é desenhado: uma camada HDR transparente por cima da janela.
///
/// A placa de vídeo pode demorar para dar o próximo quadro (com o Lightroom
/// exportando, por exemplo), e quem espera é uma fila só do brilho: a janela
/// continua atendendo.
final class GlowSurface: @unchecked Sendable {
    /// Cada brilho do `Glow.metal`, preparado uma vez só.
    final class Program: @unchecked Sendable {
        static let analysis = Program("glow_fragment")
        static let review = Program("swipe_fragment")

        let device: MTLDevice
        let pipeline: MTLRenderPipelineState

        private init?(_ name: String) {
            guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary(),
                  let vertex = library.makeFunction(name: "glow_vertex"),
                  let fragment = library.makeFunction(name: name) else { return nil }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .rgba16Float
            guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
            self.device = device
            self.pipeline = pipeline
        }
    }

    let layer = CAMetalLayer()
    private let pipeline: MTLRenderPipelineState
    private let commands: MTLCommandQueue
    private let queue = DispatchQueue(label: "photoeditor.glow", qos: .userInteractive)
    private let lock = NSLock()
    /// O próximo quadro. Um novo toma o lugar do que ainda não foi desenhado.
    private var next: [Float]?
    private var isDrawing = false

    init?(_ program: Program?) {
        guard let program, let commands = program.device.makeCommandQueue() else { return nil }
        pipeline = program.pipeline
        self.commands = commands
        layer.device = program.device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        layer.wantsExtendedDynamicRangeContent = true
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.backgroundColor = NSColor.clear.cgColor
    }

    /// Acompanha o tamanho da janela.
    func fit(_ size: CGSize, scale: CGFloat) {
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
    }

    /// Desenha um quadro com os parâmetros do `Glow.metal`. Os dois primeiros
    /// (largura e altura) são os do quadro que a placa de vídeo der.
    func draw(_ values: [Float]) {
        guard layer.drawableSize.width > 1 else { return }
        lock.lock()
        next = values
        let isBusy = isDrawing
        isDrawing = true
        lock.unlock()
        guard !isBusy else { return }
        queue.async { [self] in
            while let values = take() {
                autoreleasepool { render(values) }
            }
        }
    }

    private func take() -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard let values = next else {
            isDrawing = false
            return nil
        }
        next = nil
        return values
    }

    private func render(_ values: [Float]) {
        guard let drawable = layer.nextDrawable(), let buffer = commands.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var values = values
        values[0] = Float(drawable.texture.width)
        values[1] = Float(drawable.texture.height)
        encoder.setRenderPipelineState(pipeline)
        values.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}
