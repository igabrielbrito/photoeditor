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
    nonisolated static let space = "photos"

    @ObservationIgnored private(set) var window = Window()
    var columns: Int { scale?.columns ?? 0 }
    @ObservationIgnored private var height = 0.0
    /// A largura das colunas todas.
    @ObservationIgnored private var width = 0.0
    /// A altura do conteúdo, contada a partir da grade.
    @ObservationIgnored private var content = 0.0
    @ObservationIgnored private var scale: GridScale?
    /// O lugar pedido, até a grade chegar nele.
    @ObservationIgnored private var wanted: Place?
    /// A grade na última vez em que a rolagem e as fotos tinham as medidas do
    /// mesmo momento. Quando o tamanho muda, umas chegam aqui antes das outras.
    @ObservationIgnored private var steady: (scale: GridScale, top: Double, height: Double)?
    @ObservationIgnored private var isEven = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// O SwiftUI conta `scrollTo(y:)` de debaixo das barras ou da borda da
    /// janela? Não está escrito em lugar nenhum: `hasArrived` confere.
    private(set) static var countsFromTheEdge = false

    private enum Place {
        /// Este lugar da grade no meio da janela.
        case center(Double)
        /// Esta foto nesta altura da janela, de 0 a 1.
        case photo(Int, at: Double)
    }

    // MARK: - Medidas

    func moved(to window: Window) {
        self.window = window
        refresh()
        if let scale, abs(window.content - content) < 2 { steady = (scale, window.top, height) }
    }

    func measured(height: Double) {
        self.height = height
        refresh()
    }

    /// - Parameters:
    ///   - frame: onde as células ficam no conteúdo.
    ///   - spacing: o espaço entre duas linhas.
    ///   - below: o espaço depois da última linha.
    ///   - selected: o lugar da foto escolhida.
    func measured(grid frame: CGRect, columns: Int, count: Int, spacing: Double, below: Double, selected: () -> Int?) {
        let rows = max(1, (count + columns - 1) / max(1, columns))
        // A janela, o painel ou as miniaturas mudaram de tamanho.
        let isResized = scale?.count == count && (scale?.columns != columns || abs(Double(frame.width) - width) > 0.5)
        width = Double(frame.width)
        content = Double(frame.maxY) + below
        scale = GridScale(top: Double(frame.minY), row: (Double(frame.height) + spacing) / Double(rows), columns: columns, count: count)
        refresh()
        if isResized, let place = wanted ?? place(keeping: selected()) { go(to: place) }
    }

    /// A foto escolhida fica onde estava. Sem ela à vista, a do meio continua
    /// no meio (e o topo continua no topo).
    private func place(keeping selected: Int?) -> Place? {
        guard let steady, steady.scale.count == scale?.count else { return nil }
        if let selected, let part = steady.scale.part(of: selected, from: steady.top, height: steady.height) { return .photo(selected, at: part) }
        guard steady.top > 1 else { return nil }
        let shown = steady.scale.visible(from: steady.top, height: steady.height)
        return .center((shown.lowerBound + shown.upperBound) / 2)
    }

    private func refresh() {
        guard let scale, height > 0 else { return }
        let now = scale.visible(from: window.top, height: height)
        if now != visible { visible = now }
    }

    // MARK: - Ir para outro lugar

    /// Põe este lugar da grade no meio da janela.
    func center(_ index: Double) { go(to: .center(index)) }

    private func go(to place: Place) {
        guard scale != nil, height > 0 else { return }
        wanted = place
        go()
        settling?.cancel()
        settling = Task { [weak self] in
            // A grade só mede as linhas quando passa por elas: num pulo grande,
            // o conteúdo muda de tamanho no caminho, e ela para em outro lugar.
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self, !self.hasArrived() else { return }
                self.go()
            }
            self?.wanted = nil
        }
    }

    /// Você rolou a grade ou andou pelas fotos: o lugar pedido antes não vale mais.
    func letGo() {
        settling?.cancel()
        wanted = nil
    }

    private var target: Double? {
        guard let wanted, let scale else { return nil }
        switch wanted {
        case let .center(index): return scale.offset(centering: index, height: height, content: window.content)
        case let .photo(photo, part): return scale.offset(placing: photo, at: part, height: height, content: window.content)
        }
    }

    private func go() {
        guard let target else { return }
        // Pedir o mesmo lugar duas vezes não faria a grade voltar para ele.
        isEven.toggle()
        position.scrollTo(y: target - (Self.countsFromTheEdge ? window.inset : 0) + (isEven ? 0.01 : 0))
    }

    /// Com tudo parado, a grade está onde devia?
    private func hasArrived() -> Bool {
        guard let target, let scale else { return true }
        if window.inset > 1, abs(abs(target - window.top) - window.inset) < 2 {
            Self.countsFromTheEdge.toggle()
            return false
        }
        guard scale.isClose(window.top, to: target) else { return false }
        wanted = nil
        return true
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
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { scroll.letGo() }
            }
            .onGeometryChange(for: Double.self) { Double($0.size.height) } action: { scroll.measured(height: $0) }
    }
}
