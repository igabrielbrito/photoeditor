import CoreImage
import Foundation
import ImageIO
import PhotoEditorCore
import UniformTypeIdentifiers
import Vision

enum AnalyzerError: LocalizedError {
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case let .unreadable(name): return "Não foi possível ler \(name)"
        }
    }
}

/// Analisa uma foto inteiramente no Mac, sem internet: metadados, prévia,
/// nitidez, exposição, rostos, olhos, "impressão digital" da cena e nota
/// estética (macOS 15+).
///
/// Usa a prévia JPEG que a câmera embute no RAW, então não precisa revelar o
/// arquivo inteiro — por isso é rápido mesmo com centenas de fotos.
struct PhotoAnalyzer: Sendable {
    /// Onde gravar as miniaturas da grade (nil = não grava).
    var thumbnailsFolder: URL?

    static let analysisSize = 1024
    static let graySize = 768
    static let thumbnailSize = 480

    func analyze(_ url: URL, id: String) async throws -> PhotoAnalysis {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw AnalyzerError.unreadable(url.lastPathComponent)
        }
        let metadata = Metadata(source: source)
        guard let preview = Self.preview(from: source, maxSize: Self.analysisSize) else {
            throw AnalyzerError.unreadable(url.lastPathComponent)
        }

        if let thumbnailsFolder {
            let target = thumbnailsFolder.appendingPathComponent(id + ".jpg")
            if let small = Self.scaled(preview, maxSize: Self.thumbnailSize) {
                Self.writeJPEG(small, to: target)
            }
        }

        let gray = Self.grayImage(from: preview, maxSize: Self.graySize)
        let sharpness = gray?.regionalSharpness() ?? 0
        let exposure = gray?.exposureStats() ?? ExposureStats(meanLuma: 0.5, highlightClip: 0, shadowClip: 0)

        var faces: [FaceInfo] = []
        var featurePrint: [Float]?
        let handler = VNImageRequestHandler(cgImage: preview, orientation: .up, options: [:])
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        let printRequest = VNGenerateImageFeaturePrintRequest()
        do {
            try handler.perform([landmarksRequest, printRequest])
            let observations = landmarksRequest.results ?? []
            var qualities: [Double?] = Array(repeating: nil, count: observations.count)
            if !observations.isEmpty {
                let qualityRequest = VNDetectFaceCaptureQualityRequest()
                qualityRequest.inputFaceObservations = observations
                try? handler.perform([qualityRequest])
                let results = qualityRequest.results ?? []
                for (index, result) in results.enumerated() where index < qualities.count {
                    qualities[index] = result.faceCaptureQuality.map { Double($0) }
                }
            }
            for (index, observation) in observations.enumerated() {
                let box = observation.boundingBox
                // Vision usa origem no canto inferior esquerdo.
                let rect = NormalizedRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                faces.append(FaceInfo(
                    bounds: rect,
                    captureQuality: qualities[index],
                    leftEyeOpenness: Self.openness(observation.landmarks?.leftEye),
                    rightEyeOpenness: Self.openness(observation.landmarks?.rightEye),
                    sharpness: gray?.laplacianVariance(in: rect.expanded(by: 1.15))
                ))
            }
            if let observation = printRequest.results?.first {
                featurePrint = Self.floats(from: observation)
            }
        } catch {
            // Sem Vision a foto ainda é analisada pela nitidez e exposição.
        }

        var aesthetic: Double?
        var utility: Bool?
        if #available(macOS 15.0, *) {
            if let scores = try? await Aesthetics.scores(for: preview) {
                aesthetic = scores.overall
                utility = scores.isUtility
            }
        }

        var temperature: Double?
        var tint: Double?
        if ImportSettings.rawExtensions.contains(url.pathExtension.lowercased()), let raw = CIRAWFilter(imageURL: url) {
            let t = Double(raw.neutralTemperature)
            if t > 1000, t < 50000 {
                temperature = t
                tint = Double(raw.neutralTint)
            }
        }

        return PhotoAnalysis(
            id: id,
            captureDate: metadata.captureDate ?? Self.modificationDate(url),
            cameraModel: metadata.cameraModel,
            lensModel: metadata.lensModel,
            iso: metadata.iso,
            shutterSeconds: metadata.shutter,
            aperture: metadata.aperture,
            focalLength: metadata.focalLength,
            pixelWidth: metadata.width,
            pixelHeight: metadata.height,
            asShotTemperature: temperature,
            asShotTint: tint,
            sharpness: sharpness,
            exposure: exposure,
            faces: faces,
            featurePrint: featurePrint,
            aestheticScore: aesthetic,
            isUtility: utility
        )
    }

    // MARK: - Metadados

    struct Metadata {
        var captureDate: Date?
        var cameraModel: String?
        var lensModel: String?
        var iso: Double?
        var shutter: Double?
        var aperture: Double?
        var focalLength: Double?
        var width: Int?
        var height: Int?

        init(source: CGImageSource) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            cameraModel = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
            lensModel = exif[kCGImagePropertyExifLensModel] as? String
            iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue
            shutter = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
            aperture = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
            focalLength = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
            width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
            height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
            if let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String, var date = Self.exifDate.date(from: raw) {
                // Frações de segundo: essenciais para ordenar rajadas.
                if let subsec = exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, let fraction = Double("0." + subsec) {
                    date.addTimeInterval(fraction)
                }
                captureDate = date
            }
        }

        static let exifDate: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            formatter.timeZone = .current
            return formatter
        }()
    }

    static func cameraModel(of url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return Metadata(source: source).cameraModel
    }

    static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    // MARK: - Imagens

    /// Prévia rápida: usa a imagem embutida no RAW; se ela for pequena demais,
    /// revela o arquivo.
    static func preview(from source: CGImageSource, maxSize: Int) -> CGImage? {
        let embedded: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, embedded as CFDictionary),
           max(image.width, image.height) >= min(maxSize, 800) {
            return image
        }
        var full = embedded
        full[kCGImageSourceCreateThumbnailFromImageAlways] = true
        return CGImageSourceCreateThumbnailAtIndex(source, 0, full as CFDictionary)
    }

    static func preview(of url: URL, maxSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return preview(from: source, maxSize: maxSize)
    }

    static func scaled(_ image: CGImage, maxSize: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxSize else { return image }
        let scale = Double(maxSize) / Double(longest)
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func grayImage(from image: CGImage, maxSize: Int) -> GrayImage? {
        let longest = max(image.width, image.height)
        let scale = longest > maxSize ? Double(maxSize) / Double(longest) : 1
        let width = max(8, Int(Double(image.width) * scale))
        let height = max(8, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? GrayImage(width: width, height: height, pixels: pixels) : nil
    }

    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.82) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    // MARK: - Vision

    /// Altura ÷ largura do contorno do olho. Olho aberto ≈ 0,3; fechado ≈ 0,1 ou menos.
    static func openness(_ region: VNFaceLandmarkRegion2D?) -> Double? {
        guard let region, region.pointCount >= 4 else { return nil }
        let points = region.normalizedPoints
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(), maxX - minX > 0 else { return nil }
        return Double((maxY - minY) / (maxX - minX))
    }

    static func floats(from observation: VNFeaturePrintObservation) -> [Float]? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        switch observation.elementType {
        case .float:
            return observation.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(count)) }
        case .double:
            return observation.data.withUnsafeBytes { $0.bindMemory(to: Double.self).prefix(count).map(Float.init) }
        default:
            return nil
        }
    }
}

/// Nota estética do macOS 15+ (a mesma tecnologia que o app Fotos usa para destaques).
@available(macOS 15.0, *)
enum Aesthetics {
    struct Scores {
        var overall: Double
        var isUtility: Bool
    }

    static func scores(for image: CGImage) async throws -> Scores {
        let request = CalculateImageAestheticsScoresRequest()
        let observation = try await request.perform(on: image)
        return Scores(overall: Double(observation.overallScore), isUtility: observation.isUtility)
    }
}
