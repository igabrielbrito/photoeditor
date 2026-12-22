import Foundation

/// O que dá para desfazer (⌘Z) e refazer (⇧⌘Z), do mais antigo ao mais novo.
///
/// Quem usa aplica cada passo e devolve o contrário dele, que vai para o outro
/// lado da história.
public struct UndoHistory<Change: Sendable>: Sendable {
    public struct Step: Sendable, Identifiable {
        public let id = UUID()
        /// O que foi feito ("Rejeitar 3 Fotos").
        public var name: String
        /// Evento a que o passo pertence.
        public var event: UUID?
        /// Quantas fotos ele guarda (o que ocupa memória).
        public var weight: Int
        /// Vários passos seguidos do mesmo grupo viram um só (cada clique num
        /// painel de ajustes, por exemplo).
        public var group: UUID?
        public var change: Change

        public init(name: String, event: UUID? = nil, weight: Int = 1, group: UUID? = nil, change: Change) {
            self.name = name
            self.event = event
            self.weight = weight
            self.group = group
            self.change = change
        }
    }

    public let maximumSteps: Int
    public let maximumWeight: Int
    private var done: [Step] = []
    private var undone: [Step] = []

    public init(maximumSteps: Int = 300, maximumWeight: Int = 15_000) {
        self.maximumSteps = maximumSteps
        self.maximumWeight = maximumWeight
    }

    public var undoName: String? { done.last?.name }
    public var redoName: String? { undone.last?.name }
    public var canUndo: Bool { !done.isEmpty }
    public var canRedo: Bool { !undone.isEmpty }
    public var next: Step? { done.last }
    public var nextRedo: Step? { undone.last }

    /// Uma ação nova: o que tinha sido desfeito não volta mais.
    /// - Parameter merging: junta o passo anterior do mesmo grupo com este e
    ///   devolve a mudança e o peso dos dois juntos (nil = não dá para juntar).
    public mutating func record(_ step: Step, merging: ((_ previous: Change, _ new: Change) -> (Change, weight: Int)?)? = nil) {
        undone = []
        if let merging, let group = step.group, let last = done.last, last.group == group, last.event == step.event,
           let (change, weight) = merging(last.change, step.change) {
            done[done.count - 1] = Step(name: step.name, event: step.event, weight: weight, group: group, change: change)
        } else {
            done.append(step)
        }
        trim()
    }

    /// - Parameter apply: aplica o passo e devolve o contrário (nil = não deu para aplicar: o passo sai da história).
    /// - Returns: o passo que foi desfeito.
    @discardableResult
    public mutating func undo(_ apply: (Step) -> Change?) -> Step? {
        guard let step = done.popLast(), let inverse = apply(step) else { return nil }
        undone.append(Step(name: step.name, event: step.event, weight: step.weight, change: inverse))
        return step
    }

    @discardableResult
    public mutating func redo(_ apply: (Step) -> Change?) -> Step? {
        guard let step = undone.popLast(), let inverse = apply(step) else { return nil }
        done.append(Step(name: step.name, event: step.event, weight: step.weight, change: inverse))
        return step
    }

    /// Uma ação nova começou (e ainda não terminou): o que tinha sido desfeito já não volta.
    public mutating func forgetUndone() { undone = [] }

    /// As fotos do evento foram analisadas de novo: voltar ao que o app tinha
    /// calculado antes não faz mais sentido.
    /// - Parameter condition: quais passos esquecer (de fábrica, todos os do evento).
    public mutating func forget(event: UUID, where condition: (Change) -> Bool = { _ in true }) {
        done.removeAll { $0.event == event && condition($0.change) }
        undone.removeAll { $0.event == event && condition($0.change) }
    }

    private mutating func trim() {
        if done.count > maximumSteps { done.removeFirst(done.count - maximumSteps) }
        var weight = done.reduce(0) { $0 + $1.weight }
        // O último passo fica sempre, por maior que seja.
        while weight > maximumWeight, done.count > 1 { weight -= done.removeFirst().weight }
    }
}
