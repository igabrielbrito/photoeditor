import SwiftUI

/// Ícone em quadrado arredondado com a cor de destaque (cartão, perfil,
/// assistente). Como os elementos do sistema, fica cinza quando a janela não
/// está ativa.
struct SymbolTile: View {
    let symbol: String
    var size: CGFloat = 64
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Image(systemName: symbol)
            .font(size >= 60 ? .largeTitle : .title)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                appearsActive ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.gray.opacity(0.55)),
                in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// Tamanho das miniaturas da grade (⌘+ / ⌘− / pinça no trackpad).
enum ThumbnailZoom {
    static let key = "thumbnailSize"
    static let defaultSize: Double = 180
    static let range: ClosedRange<Double> = 120...420

    static func clamp(_ value: Double) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    static func step(_ direction: Int) {
        let defaults = UserDefaults.standard
        let current = defaults.object(forKey: key) as? Double ?? defaultSize
        defaults.set(clamp(current + Double(direction) * 45), forKey: key)
    }
}

/// Distribui os itens em linhas, centralizadas, quebrando quando não cabem.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let contentWidth = lines.map(\.width).max() ?? 0
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(lines.count - 1, 0))
        // Ocupa a largura oferecida (e não a do conteúdo): assim o tamanho não
        // depende da própria quebra de linha, o que causaria um ciclo de layout.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? contentWidth
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX + (bounds.width - line.width) / 2
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = []
        var current = Line()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            // Meio ponto de folga para arredondamentos não mudarem a quebra.
            if needed > width + 0.5, !current.indices.isEmpty {
                lines.append(current)
                current = Line()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { lines.append(current) }
        return lines
    }
}
