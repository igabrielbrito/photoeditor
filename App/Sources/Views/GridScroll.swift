import PhotoEditorCore
import SwiftUI

/// Onde a grade está e para onde ela deve ir: a linha do tempo lê daqui a parte
/// à vista, e é por aqui que ela leva a grade para outra hora do dia.
@MainActor @Observable
final class GridScroll {
    /// O que a rolagem mostra, sem a parte debaixo das barras.
    struct Window: Equatable {
        /// A altura do conteúdo no topo da parte à vista.
        var top = 0.0
        /// O conteúdo inteiro.
        var content = 0.0
        /// Quanto as barras de cima cobrem.
        var inset = 0.0
    }

    /// Só `GridScrolling` liga nela.
    fileprivate(set) var position = ScrollPosition()
    /// As fotos à vista, contadas na ordem da grade (12,5 = da metade da 13ª em diante).
    private(set) var visible: ClosedRange<Double> = 0...0

    /// Onde a grade começa, no conteúdo da rolagem.
    static let space = "photos"

    @ObservationIgnored private(set) var window = Window()
    @ObservationIgnored private var height = 0.0
    @ObservationIgnored private var scale: GridScale?
    @ObservationIgnored private var wanted: Double?
    @ObservationIgnored private var isEven = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// O SwiftUI conta `scrollTo(y:)` de debaixo das barras ou da borda da
    /// janela? Não está escrito em lugar nenhum: `settle` confere.
    private(set) static var countsFromTheEdge = false

    // MARK: - Medidas

    func moved(to window: Window) {
        self.window = window
        refresh()
    }

    func measured(height: Double) {
        self.height = height
        refresh()
    }

    /// - Parameters:
    ///   - frame: onde as células ficam no conteúdo.
    ///   - spacing: o espaço entre duas linhas.
    func measured(grid frame: CGRect, columns: Int, count: Int, spacing: Double) {
        let rows = max(1, (count + columns - 1) / max(1, columns))
        scale = GridScale(top: Double(frame.minY), row: (Double(frame.height) + spacing) / Double(rows), columns: columns, count: count)
        refresh()
    }

    private func refresh() {
        guard let scale, height > 0 else { return }
        let now = scale.visible(from: window.top, height: height)
        if now != visible { visible = now }
    }

    // MARK: - Ir para outro lugar

    /// Põe este lugar da grade no meio da janela.
    func center(_ index: Double) {
        guard let scale, height > 0 else { return }
        wanted = scale.offset(centering: index, height: height, content: window.content)
        go()
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    private func go() {
        guard let wanted else { return }
        // Pedir o mesmo lugar duas vezes não faria a grade voltar para ele.
        isEven.toggle()
        position.scrollTo(y: wanted - (Self.countsFromTheEdge ? window.inset : 0) + (isEven ? 0.01 : 0))
    }

    /// Com tudo parado, confere se a grade ficou onde devia.
    private func settle() {
        guard let wanted, window.inset > 1 else { return }
        if abs(abs(wanted - window.top) - window.inset) < 2 {
            Self.countsFromTheEdge.toggle()
            go()
        }
        self.wanted = nil
    }
}

/// Liga a rolagem da grade ao `GridScroll`. Fica à parte para a grade não ser
/// refeita a cada passo.
struct GridScrolling: ViewModifier {
    @Bindable var scroll: GridScroll

    func body(content: Content) -> some View {
        content
            .scrollPosition($scroll.position)
            .onScrollGeometryChange(for: GridScroll.Window.self) { geometry in
                GridScroll.Window(
                    top: Double(geometry.contentOffset.y + geometry.contentInsets.top),
                    content: Double(geometry.contentSize.height),
                    inset: Double(geometry.contentInsets.top)
                )
            } action: { _, window in
                scroll.moved(to: window)
            }
            .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { scroll.measured(height: $0) }
    }
}
