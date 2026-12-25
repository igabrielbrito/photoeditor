import AppKit
import SwiftUI

/// Quanto cabe na tela, para nenhuma janela perder os botões de baixo num Mac
/// com a tela pequena (ou com o texto grande nos Ajustes do Sistema).
@MainActor
enum ScreenRoom {
    /// Sem a barra de menus e o Dock.
    private static var height: Double { Double(NSScreen.main?.visibleFrame.height ?? 800) }

    /// Uma folha presa à janela principal, que começa abaixo da barra de
    /// ferramentas. `rest` é o que a folha tem além da parte medida.
    static func sheet(_ wanted: Double, around rest: Double = 0) -> Double { min(wanted, height - 56 - rest) }

    /// Os Ajustes, sem contar as abas.
    static var settings: Double { height - 100 }
}

/// Dá ao conteúdo a altura que ele pede, até um limite: daí em diante, ele rola.
struct FittingHeight: Layout {
    let limit: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let wanted = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? wanted.width, height: min(wanted.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
