import Dispatch
import Foundation

/// Trabalho pesado e síncrono (ImageIO, Core Image, Vision) fora das threads
/// do Swift Concurrency: com todas elas presas em fotos, o andamento e a tela
/// paravam. Cada foto tem uma thread só dela e um limite de tempo: uma que
/// trava não tira o lugar das outras (nem do trabalho interno do Vision).
public enum HeavyWork {
    public enum Result<Value> {
        case finished(Value)
        /// Passou do limite. O trabalho continua lá atrás, mas o resultado é ignorado.
        case timedOut
        /// Você pausou.
        case cancelled
    }

    public static func quality(for priority: TaskPriority) -> QualityOfService {
        if priority >= .userInitiated { return .userInitiated }
        if priority >= .medium { return .default }
        return .utility
    }

    /// Pausar solta a espera na hora, mesmo com uma foto travada.
    public static func run<Value>(timeout: TimeInterval, quality: QualityOfService, _ body: @escaping @Sendable () -> Value) async -> Result<Value> {
        let gate = Gate<Value>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard gate.wait(continuation) else { return }
                let timer = Timeout { gate.open(.timedOut) }
                timer.start(after: timeout)
                let thread = Thread {
                    defer { timer.cancel() }
                    // Pausado antes de começar: nem abre a foto.
                    guard !gate.isOpen else { return }
                    #if canImport(ObjectiveC)
                    let value = autoreleasepool { body() }
                    #else
                    let value = body()
                    #endif
                    gate.open(.finished(value))
                }
                thread.name = "PhotoEditor.foto"
                thread.qualityOfService = quality
                thread.stackSize = 4 << 20
                thread.start()
            }
        } onCancel: {
            gate.open(.cancelled)
        }
    }

    /// Um limite de tempo que dá para cancelar de qualquer thread.
    private struct Timeout: @unchecked Sendable {
        private let item: DispatchWorkItem

        init(_ action: @escaping @Sendable () -> Void) { item = DispatchWorkItem(block: action) }

        func start(after seconds: TimeInterval) {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds, execute: item)
        }

        func cancel() { item.cancel() }
    }

    /// Entrega o primeiro resultado que chegar, uma vez só.
    private final class Gate<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Result<Value>, Never>?
        private var result: Result<Value>?

        var isOpen: Bool {
            lock.lock()
            defer { lock.unlock() }
            return result != nil
        }

        /// false = o resultado já tinha chegado (pausado antes de começar).
        func wait(_ continuation: CheckedContinuation<Result<Value>, Never>) -> Bool {
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(returning: result)
                return false
            }
            self.continuation = continuation
            lock.unlock()
            return true
        }

        func open(_ value: Result<Value>) {
            lock.lock()
            guard result == nil else {
                lock.unlock()
                return
            }
            result = value
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
        }
    }
}

/// Conta as fotos que travam em seguida. Uma foto ruim é só dela; várias
/// seguidas querem dizer que o macOS parou de responder: melhor parar e avisar.
struct HangWatch {
    let limit: Int
    private(set) var inARow = 0

    init(limit: Int) { self.limit = limit }

    /// true = parar.
    mutating func record(timedOut: Bool) -> Bool {
        inARow = timedOut ? inARow + 1 : 0
        return inARow >= limit
    }
}
