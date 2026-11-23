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
