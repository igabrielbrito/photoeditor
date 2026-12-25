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
    @ObservationIgnored private var grid = Grid()
    @ObservationIgnored private var scale: GridScale?
    /// O lugar pedido, até a grade chegar nele.
    @ObservationIgnored private var wanted: Place?
    /// A grade na última vez em que a rolagem e as fotos tinham as medidas do
    /// mesmo momento. Quando o tamanho muda, umas chegam aqui antes das outras.
    @ObservationIgnored private var steady: (scale: GridScale, top: Double, height: Double)?
    @ObservationIgnored private var isEven = false
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var calming: Task<Void, Never>?

    /// A grade, medida no conteúdo da rolagem.
    struct Grid {
        /// Onde as células ficam.
        var frame = CGRect.zero
        var columns = 0
        var count = 0
        /// O espaço entre duas linhas.
        var spacing = 0.0
        /// O espaço depois da última linha.
        var below = 0.0

        var bottom: Double { Double(frame.maxY) + below }
    }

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

    /// EXPERIÊNCIA: quem leva a grade para onde.
    static var trace: ((String) -> Void)?

    func moved(to window: Window) {
        if abs(window.top - self.window.top) > 400 || abs(window.content - self.window.content) > 1 { Self.trace?("y=\(Int(window.top)) h=\(Int(window.content)) grid=\(Int(grid.bottom))") }
        self.window = window
        measure()
        keepPlace()
    }

    func measured(height: Double) {
        self.height = height
        measure()
    }

    /// - Parameter selected: o lugar da foto escolhida.
    func measured(_ grid: Grid, selected: () -> Int?) {
        // A janela, o painel ou as miniaturas mudaram de tamanho.
        let isResized = scale != nil && self.grid.count == grid.count
            && (self.grid.columns != grid.columns || abs(self.grid.frame.width - grid.frame.width) > 0.5)
        Self.trace?("grid=\(Int(grid.frame.width))×\(Int(grid.frame.height)) y=\(Int(grid.frame.minY)) c=\(grid.columns) n=\(grid.count) \(isResized ? "RESIZED" : "")")
        self.grid = grid
        measure()
        if isResized, let place = wanted ?? place(keeping: selected()) { go(to: place) }
        keepPlace()
    }

    /// A altura de uma linha sai do tamanho do conteúdo, que a rolagem informa a
    /// cada passo. O tamanho da grade só vale quando tudo cabe na janela: com o
    /// Mac ocupado, o SwiftUI pode não avisar da última mudança dele, e a linha
    /// do tempo ficaria apontando para outras fotos.
    private func measure() {
        guard grid.columns > 0 else { return }
        let rows = Double(max(1, (grid.count + grid.columns - 1) / grid.columns)), top = Double(grid.frame.minY)
        let whole = window.content > height + 1 ? window.content - grid.below - top : Double(grid.frame.height)
        let scale = GridScale(top: top, row: (whole + grid.spacing) / rows, columns: grid.columns, count: grid.count)
        self.scale = scale
        guard height > 0 else { return }
        let now = scale.visible(from: window.top, height: height)
        if now != visible { visible = now }
    }

    private func keepPlace() {
        calming?.cancel()
        guard abs(window.content - grid.bottom) >= 2 else { return remember() }
        // Uma das medidas ainda está para chegar. Se não vier, vale o que há.
        calming = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { self?.remember() }
        }
    }

    private func remember() { steady = scale.map { ($0, window.top, height) } }

    /// A foto escolhida fica onde estava. Sem ela à vista, a do meio continua
    /// no meio (e o topo continua no topo).
    private func place(keeping selected: Int?) -> Place? {
        guard let steady, steady.scale.count == scale?.count else { return nil }
        if let selected, let part = steady.scale.part(of: selected, from: steady.top, height: steady.height) { return .photo(selected, at: part) }
        guard steady.top > 1 else { return nil }
        let shown = steady.scale.visible(from: steady.top, height: steady.height)
        return .center((shown.lowerBound + shown.upperBound) / 2)
    }

    // MARK: - Ir para outro lugar

    /// Põe este lugar da grade no meio da janela.
    func center(_ index: Double) { go(to: .center(index)) }

    private func go(to place: Place) {
        guard scale != nil, height > 0 else { return }
        Self.trace?("ask \(place)")
        wanted = place
        go()
        settling?.cancel()
        settling = Task { [weak self] in
            // A grade só mede as linhas quando passa por elas: num pulo grande,
            // o conteúdo muda de tamanho no caminho, e ela para em outro lugar.
            // Só terminou quando chegou e o tamanho não mudou mais.
            var last = -1.0
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self else { return }
                let content = self.window.content
                if !self.hasArrived() { self.go() } else if content == last { break }
                last = content
            }
            self?.wanted = nil
        }
    }

    /// Você rolou a grade ou andou pelas fotos: o lugar pedido antes não vale mais.
    func letGo() {
        Self.trace?("letGo")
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
        Self.trace?("scrollTo \(Int(target))")
        position.scrollTo(y: target - (Self.countsFromTheEdge ? window.inset : 0) + (isEven ? 0.01 : 0))
    }

    /// Com tudo parado, a grade está onde devia?
    private func hasArrived() -> Bool {
        guard let target, let scale else { return true }
        if window.inset > 1, abs(abs(target - window.top) - window.inset) < 2 {
            Self.countsFromTheEdge.toggle()
            return false
        }
        return scale.isClose(window.top, to: target)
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
