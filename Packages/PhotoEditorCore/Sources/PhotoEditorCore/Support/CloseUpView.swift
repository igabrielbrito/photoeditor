import Foundation

/// Onde a foto fica quando você vê o rosto de perto: em tamanho real, com o
/// rosto no meio da tela.
public struct CloseUpView: Equatable, Sendable {
    /// O tamanho da foto inteira na tela, em pontos.
    public var width: Double
    public var height: Double
    /// O centro da foto na tela.
    public var midX: Double
    public var midY: Double

    /// - Parameters:
    ///   - pixels: tamanho da foto original.
    ///   - faces: os rostos que a análise achou.
    ///   - pointer: onde o ponteiro está na foto (0–1), para escolher entre os rostos.
    public init(pixels: (width: Double, height: Double), faces: [NormalizedRect], stage: (width: Double, height: Double), displayScale: Double, pointer: (x: Double, y: Double)?) {
        let face = Self.face(among: faces, near: pointer)
        // Um pixel da foto em cada pixel da tela; rosto pequeno chega a 2x, e o
        // que não caberia na tela diminui.
        let real = pixels.width / max(displayScale, 1)
        let fit = min(stage.width, stage.height * pixels.width / max(pixels.height, 1))
        var shown = max(real, fit * 1.5)
        if let face, face.height > 0 {
            let comfortable = stage.height * 0.55 / face.height * pixels.width / max(pixels.height, 1)
            shown = min(max(comfortable, real), real * 2)
            if comfortable < real { shown = max(comfortable, fit) }
        }
        width = shown
        height = shown * pixels.height / max(pixels.width, 1)
        let center = face.map { ($0.midX, $0.midY) } ?? pointer.map { ($0.x, $0.y) } ?? (0.5, 0.5)
        midX = Self.place(center.0, size: width, stage: stage.width)
        midY = Self.place(center.1, size: height, stage: stage.height)
    }

    /// Põe o ponto no meio da tela, sem deixar sobra preta de um lado.
    private static func place(_ point: Double, size: Double, stage: Double) -> Double {
        guard size > stage else { return stage / 2 }
        let ideal = stage / 2 + (0.5 - point) * size
        return min(size / 2, max(stage - size / 2, ideal))
    }

    /// O rosto que você está apontando; sem apontar, o maior. Rostos grandes
    /// atraem de mais longe.
    static func face(among faces: [NormalizedRect], near pointer: (x: Double, y: Double)?) -> NormalizedRect? {
        guard let pointer else { return faces.max { $0.area < $1.area } }
        return faces.min { a, b in distance(a, pointer) < distance(b, pointer) }
    }

    private static func distance(_ face: NormalizedRect, _ pointer: (x: Double, y: Double)) -> Double {
        hypot(face.midX - pointer.x, face.midY - pointer.y) / max(face.area.squareRoot(), 0.01)
    }

    /// O ponto da tela na foto inteira (0–1), com a foto encaixada na área.
    /// Fora da foto: nil.
    public static func position(of point: (x: Double, y: Double), pixels: (width: Double, height: Double), in stage: (width: Double, height: Double), insets: (top: Double, leading: Double, bottom: Double, trailing: Double)) -> (x: Double, y: Double)? {
        let area = (width: stage.width - insets.leading - insets.trailing, height: stage.height - insets.top - insets.bottom)
        guard area.width > 0, area.height > 0, pixels.width > 0, pixels.height > 0 else { return nil }
        let scale = min(area.width / pixels.width, area.height / pixels.height)
        let width = pixels.width * scale, height = pixels.height * scale
        let x = (point.x - insets.leading - (area.width - width) / 2) / width
        let y = (point.y - insets.top - (area.height - height) / 2) / height
        return (0...1).contains(x) && (0...1).contains(y) ? (x, y) : nil
    }
}
