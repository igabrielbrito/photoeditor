import AppKit
import CoreImage
import Foundation

/// Imagens de exemplo (um palco com luzes), desenhadas pelo app: a prévia da
/// animação nos Ajustes e o modo demonstração usam.
enum SampleImages {
    static func thumbnails(count: Int) -> [URL] {
        (0..<count).map { drawing("sample-\($0)", hue: Double($0 % 8) / 8, brightness: 0.2 + Double($0 % 5) * 0.06, blur: $0 % 9 == 4, variant: $0) }
    }

    /// Um desenho, feito uma vez e guardado no cache.
    static func drawing(_ name: String, hue: Double, brightness: Double, blur: Bool, variant: Int) -> URL {
        let folder = AppInfo.place.caches.appendingPathComponent("Samples", isDirectory: true), url = folder.appendingPathComponent(name + ".jpg")
        guard !FileManager.default.fileExists(atPath: url.path) else { return url }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var generator = SeededGenerator(seed: UInt64(99 + variant))
        if let image = stage(hue: hue, brightness: brightness, blur: blur, variant: variant, generator: &generator) {
            PhotoAnalyzer.writeJPEG(image, to: url)
        }
        return url
    }

    private static func stage(hue: Double, brightness: Double, blur: Bool, variant: Int, generator: inout SeededGenerator) -> CGImage? {
        let width = 480, height = 320
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let base = NSColor(hue: hue, saturation: 0.7, brightness: brightness * 0.5, alpha: 1).cgColor
        let deep = NSColor(hue: hue, saturation: 0.9, brightness: 0.04, alpha: 1).cgColor
        let gradient = CGGradient(colorsSpace: nil, colors: [base, deep] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: 0, y: 0), options: [])

        // Feixes de luz
        for beam in 0..<4 {
            let x = CGFloat(Double(beam) / 3 * Double(width))
            let color = NSColor(hue: (hue + Double(beam) * 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 1, alpha: 0.22).cgColor
            context.setFillColor(color)
            context.move(to: CGPoint(x: x, y: CGFloat(height)))
            context.addLine(to: CGPoint(x: x - 70 + CGFloat(variant % 3) * 20, y: 0))
            context.addLine(to: CGPoint(x: x + 70, y: 0))
            context.closePath()
            context.fillPath()
        }
        // Luzes
        for _ in 0..<6 {
            let x = CGFloat.random(in: 0...CGFloat(width), using: &generator)
            let y = CGFloat.random(in: CGFloat(height) * 0.6...CGFloat(height), using: &generator)
            let radius = CGFloat.random(in: 18...60, using: &generator)
            let light = NSColor(hue: (hue + 0.1).truncatingRemainder(dividingBy: 1), saturation: 0.3, brightness: 1, alpha: 0.9).cgColor
            let clear = NSColor(hue: hue, saturation: 0.3, brightness: 1, alpha: 0).cgColor
            let glow = CGGradient(colorsSpace: nil, colors: [light, clear] as CFArray, locations: [0, 1])!
            context.drawRadialGradient(glow, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: radius, options: [])
        }
        // Silhuetas
        context.setFillColor(NSColor(white: 0.02, alpha: 0.92).cgColor)
        for person in 0..<5 {
            let x = CGFloat(40 + person * 95 + (variant % 4) * 6)
            let headY = CGFloat(110 + (person % 2) * 14)
            context.fillEllipse(in: CGRect(x: x, y: headY, width: 34, height: 40))
            context.fill(CGRect(x: x - 14, y: 0, width: 62, height: headY - 4))
        }
        if brightness > 0.8 {
            context.setFillColor(NSColor(white: 1, alpha: 0.75).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        guard let image = context.makeImage() else { return nil }
        guard blur else { return image }
        let filtered = CIImage(cgImage: image).clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        return CIContext().createCGImage(filtered, from: filtered.extent)
    }
}

/// Gerador pseudoaleatório determinístico (mesmas imagens a cada execução).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
