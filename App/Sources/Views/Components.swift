import SwiftUI

extension View {
    /// Os botões de baixo de uma folha: grandes e com a mesma margem em todas.
    func sheetFooter(top: Double = 4) -> some View {
        controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.top, top)
            .padding(.bottom, 20)
    }
}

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

extension Color {
    /// Laranja de aviso que dá para ler como texto: o laranja do sistema fica
    /// com contraste 2,3 sobre branco; este passa de 4,5 no claro e no escuro.
    static let warningText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.62, blue: 0.24, alpha: 1)
            : NSColor(srgbRed: 0.66, green: 0.31, blue: 0, alpha: 1)
    })
    /// Verde e vermelho para escrever branco em cima (5 de contraste; os do
    /// sistema ficam em 2 e 3,4).
    static let keepFill = Color(red: 0.106, green: 0.498, blue: 0.231)
    static let rejectFill = Color(red: 0.784, green: 0.157, blue: 0.118)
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

/// Etiqueta "P&B": a edição da foto é em preto e branco (a prévia mostra as
/// cores da câmera).
struct MonochromeTag: View {
    var body: some View {
        Text("P&B")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(7)
            .help("A edição desta foto é em preto e branco")
            .accessibilityLabel("Edição em preto e branco")
    }
}

/// Mostra uma pasta e deixa escolher outra. (`path` pode ser um texto como
/// "Escolher…" quando ainda não há pasta.)
struct FolderButton: View {
    let path: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(path.hasPrefix("/") ? Finder.displayPath(URL(fileURLWithPath: path)) : path)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: "folder")
            }
        }
        .help(path)
    }
}
