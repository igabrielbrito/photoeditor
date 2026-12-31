import Foundation

/// Filas de trabalho, uma por evento (ou por perfil). Em cada fila, um trabalho
/// só começa quando o anterior termina, na ordem em que foram pedidos.
@MainActor
final class WorkQueues {
    private var last: [UUID: (number: Int, end: Task<Void, Never>)] = [:]
    private var count = 0

    /// Quem tem trabalho na fila.
    var busy: Set<UUID> { Set(last.keys) }

    /// Entra na fila agora; o trabalho começa quando chegar a vez dele.
    @discardableResult
    func add<Value: Sendable>(_ id: UUID, _ work: @escaping @MainActor () async -> Value) -> Task<Value, Never> {
        count += 1
        let number = count, previous = last[id]?.end
        let task = Task { () -> Value in
            await previous?.value
            let value = await work()
            if last[id]?.number == number { last[id] = nil }
            return value
        }
        last[id] = (number, Task { _ = await task.value })
        return task
    }

    /// Espera o que já está na fila.
    func wait(for id: UUID) async { await last[id]?.end.value }
}
