import Foundation

/// As fotos escolhidas na grade, como no Finder: um clique escolhe uma, ⌘ põe
/// ou tira, ⇧ vai até ali e ⌘A escolhe todas.
public struct GridSelection: Equatable, Sendable {
    public private(set) var ids: Set<String> = []
    /// A foto que o painel mostra e de onde as setas partem.
    public private(set) var current: String?
    /// De onde o ⇧ conta.
    private var anchor: String?

    public init() {}

    public enum Click: Sendable {
        /// Só esta.
        case only
        /// ⌘: põe ou tira esta.
        case toggle
        /// ⇧: todas até esta.
        case extend
    }

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }
    public func contains(_ id: String) -> Bool { ids.contains(id) }

    /// As escolhidas, na ordem da grade (que só é montada se houver mais de uma).
    public func ordered(in order: @autoclosure () -> [String]) -> [String] {
        ids.count > 1 ? order().filter(ids.contains) : Array(ids)
    }

    /// A foto e as outras escolhidas, se ela for uma delas (o menu do botão direito).
    public func including(_ id: String, in order: @autoclosure () -> [String]) -> [String] {
        ids.contains(id) ? ordered(in: order()) : [id]
    }

    /// As fotos escolhidas, na ordem do evento.
    public func photos(in photos: [SessionPhoto]) -> [SessionPhoto] {
        guard ids.count > 1 else { return ids.first.flatMap { id in photos.first { $0.id == id } }.map { [$0] } ?? [] }
        return photos.filter { ids.contains($0.id) }
    }

    public mutating func select(_ id: String, _ click: Click = .only, in order: [String] = []) {
        switch click {
        case .only:
            ids = [id]
            current = id
            anchor = id
        case .toggle:
            if ids.contains(id) {
                ids.remove(id)
                if current == id { current = order.last(where: ids.contains) }
            } else {
                ids.insert(id)
                current = id
            }
            anchor = current
        case .extend:
            guard let start = order.firstIndex(of: anchor ?? current ?? id), let end = order.firstIndex(of: id) else {
                select(id)
                return
            }
            ids = Set(order[min(start, end)...max(start, end)])
            current = id
        }
    }

    /// Anda com as setas. Sem nenhuma escolhida, começa na primeira.
    public mutating func move(by offset: Int, extending: Bool = false, in order: [String]) {
        guard !order.isEmpty else { return }
        guard let current, let index = order.firstIndex(of: current) else {
            select(order[0])
            return
        }
        let next = order[min(max(index + offset, 0), order.count - 1)]
        select(next, extending ? .extend : .only, in: order)
    }

    public mutating func selectAll(in order: [String]) {
        guard !order.isEmpty else { return }
        ids = Set(order)
        if current.map(ids.contains) != true { current = order[0] }
        anchor = order[0]
    }

    public mutating func clear() {
        self = GridSelection()
    }

    /// A grade mudou (outro filtro, ou as fotos decididas saíram dela): tira
    /// as que não aparecem mais. Se não sobrar nenhuma, escolhe a seguinte à
    /// que estava aberta.
    public mutating func refresh(from old: [String], to new: [String]) {
        guard !ids.isEmpty else { return }
        let visible = Set(new)
        guard !ids.isSubset(of: visible) else { return }
        let previous = current
        ids.formIntersection(visible)
        if let current, !visible.contains(current) { self.current = new.last(where: ids.contains) }
        if let anchor, !visible.contains(anchor) { self.anchor = current }
        guard ids.isEmpty else { return }
        clear()
        guard let previous, let index = old.firstIndex(of: previous) else {
            if let first = new.first { select(first) }
            return
        }
        let next = old[index...].first(where: visible.contains) ?? old[..<index].last(where: visible.contains)
        if let next { select(next) }
    }
}
