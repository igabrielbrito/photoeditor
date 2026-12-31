import AppKit
import os
import PhotoEditorModel

/// Anota no registro quando a janela para de atender: por quanto tempo e em que
/// tela. Se passar de dois segundos, guarda também o que o app estava fazendo.
///
/// A conta vai de quando a thread da janela acorda até ela voltar a dormir, já
/// com a tela desenhada. Com o app parado, não gasta nada.
@MainActor
final class WindowWatch {
    private let model: AppModel
    private var stalls = StallLog()
    /// Desde quando a thread da janela está ocupada (0 = está livre).
    private let busySince = OSAllocatedUnfairLock(initialState: UInt64(0))
    private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    private var isTicking = false

    init(_ model: AppModel) {
        self.model = model
    }

    func start() {
        let busySince = busySince
        observe(.afterWaiting, order: .min) { busySince.withLock { $0 = DispatchTime.now().uptimeNanoseconds } }
        observe(.beforeWaiting, order: .max) { [weak self] in self?.rested() }

        // Quem vê uma pausa enquanto ela acontece é outra thread, e só com o app na frente.
        let logs = model.place.logs, capture = model.tools.captureHang
        timer.setEventHandler { @Sendable in
            let since = busySince.withLock { $0 }
            guard since > 0, DispatchTime.now().uptimeNanoseconds &- since > 2_000_000_000 else { return }
            capture(logs)
        }
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(500))
        for (name, isActive) in [(NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(isActive) }
            }
        }
        tick(NSApp.isActive)
    }

    private func rested() {
        let start = busySince.withLock { since -> UInt64 in
            defer { since = 0 }
            return since
        }
        guard start > 0 else { return }
        let now = DispatchTime.now().uptimeNanoseconds, seconds = Double(now &- start) / 1_000_000_000
        guard seconds >= StallLog.limit, let line = stalls.line(for: seconds, at: Double(now) / 1_000_000_000, place: model.whereabouts) else { return }
        model.log.write(line)
    }

    private func tick(_ on: Bool) {
        guard on != isTicking else { return }
        isTicking = on
        if on { timer.resume() } else { timer.suspend() }
    }

    private func observe(_ activity: CFRunLoopActivity, order: CFIndex, _ action: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activity.rawValue, true, order) { _, _ in
            MainActor.assumeIsolated { action() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
