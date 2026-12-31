import Foundation
import Observation
import PhotoEditorCore

/// A fila da revisão: as fotos, onde você está e o que vem depois. Fica fora da
/// janela para cada passo só mexer na foto e na tira de miniaturas, e não na
/// barra de ferramentas.
@MainActor
@Observable
public final class ReviewList {
    public private(set) var scope: ReviewScope = .remaining
    /// As fotos escolhidas na grade, se a revisão foi aberta com elas.
    public private(set) var chosen: [String] = []
    /// Fixa enquanto você revisa: decidir não tira a foto da lista.
    public private(set) var queue: [String] = []
    /// A foto à vista (nenhuma no fim da lista).
    public private(set) var current: String?
    public private(set) var isFinished = false

    private let model: AppModel
    private let event: UUID
    /// Onde `current` está na fila.
    @ObservationIgnored private var index = 0
    /// Onde cada foto está no evento.
    @ObservationIgnored private var positions: [String: Int] = [:]

    public init(model: AppModel, event: UUID) {
        self.model = model
        self.event = event
    }

    // MARK: - Montar a fila

    /// Começa com o que foi pedido.
    public func open(_ request: ReviewRequest) {
        chosen = request.chosen
        show(request.scope, from: request.startID)
    }

    /// Monta a fila de novo, a partir de uma foto (ou da primeira).
    public func show(_ newScope: ReviewScope, from start: String? = nil) {
        locate()
        scope = newScope
        queue = newScope == .chosen ? chosen.filter { positions[$0] != nil } : model.reviewQueue(newScope, of: event)
        go(to: start.flatMap { queue.firstIndex(of: $0) } ?? 0)
    }

    /// Outro cartão do evento terminou de ser analisado: as fotos novas entram
    /// no fim da fila, sem mexer na que você está vendo.
    public func addNewPhotos() {
        locate()
        let known = Set(queue), end = queue.count
        let new = model.reviewQueue(scope, of: event).filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        queue += new
        if isFinished { go(to: end) }
    }

    private func locate() {
        let photos = model.session(event)?.photos ?? []
        positions = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Andar

    /// Depois de decidir: a próxima, ou o fim da lista.
    public func advance() {
        guard current != nil else { return }
        go(to: index + 1)
    }

    /// Anda sem decidir, e para nas pontas. Do fim da lista, volta para a última.
    public func step(_ delta: Int) {
        guard !queue.isEmpty else { return }
        go(to: isFinished ? queue.count - 1 : min(max(index + delta, 0), queue.count - 1))
    }

    public func go(to photoID: String) {
        if let position = queue.firstIndex(of: photoID) { go(to: position) }
    }

    public func restart() { go(to: 0) }

    /// Está na última foto: a próxima decisão termina a lista.
    public var isLast: Bool { index == queue.count - 1 }

    /// Volta para a foto que acabou de ser desfeita. false = não era daqui.
    public func follow(_ undone: UndoneStep) -> Bool {
        guard undone.event == event, let first = undone.photoIDs.first else { return false }
        if undone.photoIDs.count > 1, scope == .remaining {
            // Voltaram muitas de uma vez: entram de novo na fila.
            show(scope, from: first)
        } else if queue.contains(first) {
            go(to: first)
        } else {
            return false
        }
        return true
    }

    /// Só avisa as telas do que mudou de verdade.
    private func go(to position: Int) {
        index = position
        let photo = queue.indices.contains(position) ? queue[position] : nil
        if current != photo { current = photo }
        if isFinished != (photo == nil) { isFinished = photo == nil }
    }

    // MARK: - As fotos

    public var photo: SessionPhoto? { current.flatMap { photo($0) } }

    public func photo(_ id: String) -> SessionPhoto? {
        guard let photos = model.session(event)?.photos else { return nil }
        if let position = positions[id], photos.indices.contains(position), photos[position].id == id { return photos[position] }
        return photos.first { $0.id == id }
    }

    /// As próximas fotos (e as duas de trás), para abrir antes de você chegar nelas.
    public var nearby: [String] {
        [1, 2, 3, 4, 5, 6, -1, -2].compactMap { queue.indices.contains(index + $0) ? queue[index + $0] : nil }
    }
}
