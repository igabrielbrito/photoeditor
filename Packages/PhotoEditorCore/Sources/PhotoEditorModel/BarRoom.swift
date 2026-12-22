import Foundation

/// Quanto cabe na barra de ferramentas do evento.
///
/// A conta usa só o espaço que a janela dá, nunca o que a tela mostra: quando
/// uma coisa dependia da outra, as colunas da janela ficavam se ajustando sem
/// parar, e o macOS fechava o app.
public enum BarRoom: Int, Comparable, Sendable {
    /// O que mostrar (todas, mantidas ou rejeitadas) vira um menu.
    case narrow
    /// Saem os botões que também estão no painel, e o do Lightroom fica sem texto.
    case tight
    case regular
    /// Com a quantidade de fotos em cada filtro.
    case roomy

    /// - content: a largura das fotos e do painel, juntos.
    /// - window: a largura da janela.
    public init(content: Double, window: Double) {
        // Com a barra lateral escondida, os botões da janela ficam nesta barra.
        let width = window - content < 100 ? content - 160 : content
        switch width {
        case ..<860: self = .narrow
        case ..<960: self = .tight
        case ..<1160: self = .regular
        default: self = .roomy
        }
    }

    public static func < (one: BarRoom, other: BarRoom) -> Bool { one.rawValue < other.rawValue }
}

/// As larguras das colunas da janela principal. Nem com as laterais no máximo,
/// na menor janela, as fotos ficam com menos que o mínimo delas.
public enum Columns {
    public static let window = 960.0
    public static let sidebar = 210.0...300.0
    /// O mínimo das fotos, e o de qualquer tela à direita da barra lateral. É
    /// sempre o mesmo: se ele muda com o conteúdo, as colunas do sistema
    /// disputam espaço sem parar, e o macOS 27 fecha o app.
    public static let content = 300.0
    public static let panel = 280.0...360.0
}
