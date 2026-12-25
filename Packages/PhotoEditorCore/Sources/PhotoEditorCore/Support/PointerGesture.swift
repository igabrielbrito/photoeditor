import Foundation

/// O gesto de decidir só com o ponteiro, sem clicar: um movimento curto,
/// rápido e reto para um dos lados.
///
/// O que separa um gesto de um passeio do mouse pela tela:
/// - começa com o ponteiro parado dentro da foto;
/// - é rápido e quase na horizontal;
/// - termina dentro da foto. Quem passa direto está indo a outro lugar (um
///   botão, a tira de miniaturas, outro monitor);
/// - a volta não conta: depois de decidir, o ponteiro precisa parar de novo, e
///   para o lado contrário só vale um movimento bem mais rápido que uma volta;
/// - depois de arrastar uma foto com o botão apertado, nem esse vale: a volta
///   é para pegar a próxima.
public struct PointerGesture: Sendable {
    public enum Direction: Sendable { case left, right }

    /// O que aconteceu com o último movimento.
    public struct Update: Equatable, Sendable {
        /// Quanto falta para decidir (−1 esquerda … 1 direita). Zero: nada em andamento.
        public var progress: Double
        /// O gesto terminou: decide para este lado.
        public var decision: Direction?
        /// Chame `settle(at:)` neste instante, se o ponteiro não se mexer antes.
        public var settlesAt: Double?

        public init(progress: Double = 0, decision: Direction? = nil, settlesAt: Double? = nil) {
            self.progress = progress
            self.decision = decision
            self.settlesAt = settlesAt
        }
    }

    private struct Sample: Sendable { var time, x, y: Double }
    private struct Candidate: Sendable { var direction: Direction, time: Double }

    /// Parar por este tempo arma o próximo gesto.
    static let rest = 0.12
    /// Velocidade média mínima, em pontos por segundo.
    static let minimumSpeed = 450.0
    /// A mesma, para o lado contrário do último gesto: voltar com calma não decide.
    static let minimumReturnSpeed = 675.0
    /// Inclinação máxima em relação à horizontal.
    static let maximumSlope = tan(25 * Double.pi / 180)
    /// Abaixo desta velocidade o ponteiro está chegando, não passando.
    static let arrivalSpeed = 250.0
    /// Andou o bastante, mas continua correndo por mais este tempo: está
    /// passando, não decidindo.
    static let longestStroke = 0.6
    /// Faixa perto da borda em que o gesto não vale.
    static let margin = 70.0
    /// Parar a esta distância de onde a foto foi solta: a mão já voltou.
    static let comeback = 80.0

    /// Quanto a mão precisa andar.
    public let sensitivity: GestureSensitivity
    /// Quanto o ponteiro corre além do normal (`GestureSensitivity.reach`).
    public var reach = 1.0
    private var last: Sample?
    /// Onde o ponteiro está parado, e desde quando.
    private var still: Sample?
    /// De onde o gesto em andamento saiu.
    private var anchor: Sample?
    private var startedAt = 0.0
    /// Já andou o bastante; falta ver se fica dentro da foto.
    private var candidate: Candidate?
    /// O último gesto que decidiu, até o ponteiro voltar ou começar outro.
    private var decided: Direction?
    /// Para que lado a última foto foi arrastada, até o ponteiro parar longe dali.
    private var dropped: Direction?
    private var dropSpot: Sample?

    public init(_ sensitivity: GestureSensitivity = .balanced) { self.sensitivity = sensitivity }

    /// O ponteiro se mexeu dentro da área da foto.
    public mutating func move(x: Double, y: Double, at time: Double, width: Double, height: Double) -> Update {
        let now = Sample(time: time, x: x, y: y)
        let speed = last.map { hypot(x - $0.x, y - $0.y) / max(1e-6, time - $0.time) } ?? 0
        last = now
        if dropped != nil, dropSpot == nil { dropSpot = now }
        // Saiu de onde estava parado? Se ficou o bastante, o gesto começa ali.
        var rested: Sample?
        if let spot = still, hypot(x - spot.x, y - spot.y) < sensitivity.tremor {
            // Continua parado.
        } else {
            if let spot = still, time - spot.time >= Self.rest { rested = spot }
            still = now
        }

        guard isInside(now, width: width, height: height) else {
            anchor = nil
            candidate = nil
            return Update()
        }
        if let candidate {
            if speed < Self.arrivalSpeed { return decide(candidate) }
            if time - candidate.time <= Self.longestStroke { return waiting(candidate, since: time) }
            self.candidate = nil
            return Update()
        }
        let distance = sensitivity.pointerDistance(width: width, reach: reach)
        if let rested, isInside(rested, width: width, height: height) {
            anchor = rested
            startedAt = time
            if let spot = dropSpot, hypot(rested.x - spot.x, rested.y - spot.y) >= Self.comeback { endDrop() }
        }
        guard let start = anchor else { return Update() }

        let dx = x - start.x, dy = y - start.y
        let direction: Direction = dx > 0 ? .right : .left
        let returning = decided != nil && direction != decided
        if let dropped, direction != dropped {
            anchor = nil
            return Update()
        }
        let straight = abs(dy) <= Self.maximumSlope * abs(dx)
        let slow = time - startedAt > distance / (returning ? Self.minimumReturnSpeed : Self.minimumSpeed)
        if slow || (!straight && hypot(dx, dy) > distance * 0.35) {
            // Não é um gesto: só vale parando de novo.
            anchor = nil
            if returning { decided = nil }
            return Update()
        }
        guard hypot(dx, dy) >= distance, straight else {
            return Update(progress: straight && !returning ? max(-1, min(1, dx / distance)) : 0)
        }
        let new = Candidate(direction: direction, time: time)
        candidate = new
        anchor = nil
        return waiting(new, since: time)
    }

    /// Chegou a hora marcada em `settlesAt` sem nenhum movimento: o ponteiro
    /// parou dentro da foto.
    public mutating func settle() -> Update {
        guard let candidate else { return Update() }
        return decide(candidate)
    }

    /// O ponteiro saiu da foto, ou a decisão veio por outro caminho.
    public mutating func cancel() {
        last = nil
        still = nil
        anchor = nil
        candidate = nil
        decided = nil
    }

    /// Decidiu uma foto arrastando para este lado.
    public mutating func release(toward direction: Direction) {
        cancel()
        dropped = direction
        dropSpot = nil
    }

    private mutating func endDrop() {
        dropped = nil
        dropSpot = nil
    }

    private mutating func decide(_ candidate: Candidate) -> Update {
        self.candidate = nil
        anchor = nil
        still = last
        decided = candidate.direction
        return Update(decision: candidate.direction)
    }

    private func waiting(_ candidate: Candidate, since time: Double) -> Update {
        Update(progress: candidate.direction == .right ? 1 : -1, settlesAt: time + Self.rest)
    }

    private func isInside(_ point: Sample, width: Double, height: Double) -> Bool {
        let vertical = Self.margin * 0.6
        return point.x >= Self.margin && point.x <= width - Self.margin && point.y >= vertical && point.y <= height - vertical
    }
}

/// Dois dedos no trackpad: para os lados decide, para cima e para baixo anda
/// pelas fotos.
///
/// A foto acompanha os dedos e só é decidida quando eles saem do trackpad:
/// quem se arrepende volta antes de soltar.
public struct SwipeGesture: Sendable {
    /// Quanto andam para passar uma foto.
    static let stepDistance = 45.0
    /// Menos que isto pode ser só a mão encostando.
    static let minimumMove = 16.0
    /// Soltar em movimento vale como andar mais este tempo.
    static let throwTime = 0.12
    /// Uma jogada curta ainda precisa andar esta parte do caminho.
    static let minimumThrow = 0.45

    private struct Sample: Sendable { var time, x: Double }
    private enum Axis { case horizontal, vertical }

    public let sensitivity: GestureSensitivity
    private var axis: Axis?
    private var x = 0.0
    private var y = 0.0
    /// Os últimos movimentos, para saber a velocidade ao soltar.
    private var trail: [Sample] = []

    public init(_ sensitivity: GestureSensitivity = .balanced) { self.sensitivity = sensitivity }

    /// Quanto falta para decidir (−1 esquerda … 1 direita).
    public var progress: Double { axis == .horizontal ? max(-1, min(1, x / sensitivity.swipeDistance)) : 0 }

    /// Os dedos andaram. `inverted`: rolagem natural desligada nos Ajustes do
    /// macOS, que troca o sinal: a foto segue os dedos do mesmo jeito.
    /// - Returns: quantas fotos andar (positivo: para frente).
    public mutating func scroll(dx: Double, dy: Double, inverted: Bool, at time: Double) -> Int {
        x += dx * (inverted ? -1 : 1)
        // Para cima e para baixo vale o sentido da rolagem do Mac.
        y += dy
        if axis == nil, max(abs(x), abs(y)) >= Self.minimumMove { axis = abs(x) > abs(y) ? .horizontal : .vertical }
        trail.append(Sample(time: time, x: x))
        trail.removeAll { time - $0.time > 0.1 }
        guard axis == .vertical else { return 0 }
        let steps = Int(-y / Self.stepDistance)
        y += Double(steps) * Self.stepDistance
        return steps
    }

    /// Os dedos saíram do trackpad: para que lado a foto vai (nil = volta para o lugar).
    public func release(at time: Double) -> PointerGesture.Direction? {
        guard axis == .horizontal else { return nil }
        var speed = 0.0
        // Quem parou antes de soltar não jogou a foto.
        if let first = trail.first, let last = trail.last, last.time > first.time, time - last.time < 0.06 {
            speed = (last.x - first.x) / (last.time - first.time)
        }
        let distance = sensitivity.swipeDistance, landing = x + speed * Self.throwTime
        guard abs(x) >= distance * Self.minimumThrow, abs(landing) >= distance, (landing > 0) == (x > 0) else { return nil }
        return x > 0 ? .right : .left
    }
}
