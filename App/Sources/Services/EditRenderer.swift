import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import PhotoEditorCore

/// Aplica a prévia da edição numa foto que já está aberta, na placa de vídeo.
enum EditRenderer {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    /// Pontos por lado da tabela de cores.
    private static let cubeSize = 33

    @MainActor
    static func image(_ photo: NSImage, with edit: EditPreview) async -> NSImage? {
        guard let source = photo.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await Task.detached(priority: .userInitiated) { render(source, edit) }.value
    }

    private static func render(_ source: CGImage, _ edit: EditPreview) -> NSImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = CIImage(cgImage: source)
        filter.cubeDimension = Float(cubeSize)
        filter.cubeData = edit.cube(size: cubeSize).withUnsafeBytes { Data($0) }
        filter.colorSpace = space
        guard var output = filter.outputImage else { return nil }
        if let crop = edit.crop {
            // O Core Image conta de baixo para cima.
            let whole = output.extent
            let area = CGRect(x: whole.minX + crop.x * whole.width, y: whole.minY + (1 - crop.maxY) * whole.height, width: crop.width * whole.width, height: crop.height * whole.height)
            output = output.cropped(to: area.integral.intersection(whole))
        }
        guard let result = context.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: space) else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
    }
}
