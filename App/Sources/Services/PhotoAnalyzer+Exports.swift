import CoreGraphics
import Foundation
import ImageIO
import PhotoEditorCore

extension PhotoAnalyzer {
    /// Uma foto exportada: os dados da câmera e ela bem pequena, para comparar.
    static func readExport(_ url: URL) -> ExportReading? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              // Da própria imagem: a miniatura embutida pode ser de antes da edição.
              let image = exportThumbnail(from: source, maxSize: 256) else { return nil }
        let metadata = Metadata(source: source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let isTurned = (metadata.orientation ?? 1) >= 5
        let width = metadata.width ?? 0, height = metadata.height ?? 0
        return ExportReading(
            width: isTurned ? height : width,
            height: isTurned ? width : height,
            taken: exif[kCGImagePropertyExifDateTimeOriginal] as? String,
            fraction: exif[kCGImagePropertyExifSubsecTimeOriginal] as? String,
            camera: metadata.cameraModel,
            serial: metadata.serial,
            look: look(of: image),
            xmp: ["jpg", "jpeg"].contains(url.pathExtension.lowercased()) ? nil : xmp(of: source)
        )
    }

    /// Para mostrar na tela, sem abrir o arquivo inteiro.
    static func exportThumbnail(of url: URL, maxSize: Int) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary).flatMap { exportThumbnail(from: $0, maxSize: maxSize) }
    }

    private static func exportThumbnail(from source: CGImageSource, maxSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func xmp(of source: CGImageSource) -> String? {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil), let data = CGImageMetadataCreateXMPData(metadata, nil) else { return nil }
        return String(data: data as Data, encoding: .utf8)
    }

    private static func look(of image: CGImage) -> PhotoLook? {
        let side = PhotoLook.side
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        return PhotoLook(pixels: bytes.enumerated().filter { $0.offset % 4 != 3 }.map(\.element))
    }

    #if DEMO
    /// Para os testes no Mac: um JPEG com os dados da câmera e, se pedido, os
    /// ajustes, do jeito que o Lightroom grava.
    static func writeExport(of picture: URL, to url: URL, width: Int, quality: Double, taken: String?, fraction: String = "", settings: String? = nil) -> Bool {
        guard let original = preview(of: picture, maxSize: 480) else { return false }
        let height = width * original.height / original.width
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        context.interpolationQuality = .high
        context.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return false }
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let taken {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken, kCGImagePropertyExifSubsecTimeOriginal: fraction] as [CFString: Any]
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFModel: "Canon EOS 6D"] as [CFString: Any]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return false }
        var file = data as Data
        if let settings {
            // Logo depois do começo do JPEG, como manda o formato.
            let xmp = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><rdf:Description rdf:about=\"\" xmlns:crs=\"http://ns.adobe.com/camera-raw-settings/1.0/\" \(settings)/></rdf:RDF></x:xmpmeta>"
            let body = Data("http://ns.adobe.com/xap/1.0/\0".utf8) + Data(xmp.utf8), length = body.count + 2
            let header = Data([0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 255)])
            file = file.prefix(2) + header + body + file.dropFirst(2)
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? file.write(to: url)) != nil
    }
    #endif
}
