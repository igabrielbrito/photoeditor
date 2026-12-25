#if DEMO
import AppKit

/// Quem pede para ser arrumado de novo sem parar, dentro da mesma volta do app.
/// O macOS fecha o app quando isso acontece, e o registro dele esconde os nomes:
/// aqui eles ficam nas anotações do teste da janela, com o caminho de quem pediu.
@MainActor
enum LayoutWatch {
    fileprivate enum Request: String { case layout = "arrumar", constraints = "medir" }

    private struct Part: Hashable {
        let view: ObjectIdentifier
        let request: Request
    }

    private static var note: ((String) -> Void)?
    private static var asked: [Part: Int] = [:]
    private static var told: Set<String> = []

    static func start(_ note: @escaping (String) -> Void) {
        self.note = note
        trade(#selector(setter: NSView.needsLayout), #selector(NSView.watchedLayout(_:)))
        trade(#selector(setter: NSView.needsUpdateConstraints), #selector(NSView.watchedConstraints(_:)))
        // Cada volta do app começa do zero.
        let turn = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeTimers.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { asked.removeAll(keepingCapacity: true) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), turn, .commonModes)
    }

    private static func trade(_ original: Selector, _ watched: Selector) {
        guard let original = class_getInstanceMethod(NSView.self, original),
              let watched = class_getInstanceMethod(NSView.self, watched) else { return }
        method_exchangeImplementations(original, watched)
    }

    fileprivate static func count(_ view: NSView, _ request: Request) {
        let part = Part(view: ObjectIdentifier(view), request: request)
        let times = (asked[part] ?? 0) + 1
        asked[part] = times
        if times == 60 { tell(view, request) }
    }

    private static func tell(_ view: NSView, _ request: Request) {
        let path = sequence(first: view, next: { $0.superview }).prefix(9)
            .map { "\(String(describing: type(of: $0)).prefix(80)) \(Int($0.frame.width))×\(Int($0.frame.height))" }
            .joined(separator: " < ")
        guard told.count < 8, told.insert(request.rawValue + path).inserted else { return }
        note?("laço: \(request.rawValue) \(path)")
        for line in Thread.callStackSymbols.dropFirst(3).prefix(34) {
            // "12  AppKit   0x00000001982b00e4 -[NSWindow …] + 1732"
            let words = line.split(separator: " ")
            guard let address = words.firstIndex(where: { $0.hasPrefix("0x") }), address > 0 else { continue }
            note?("   \(words[1..<address].joined(separator: " ")) \(words[(address + 1)...].joined(separator: " ").prefix(170))")
        }
    }
}

private extension NSView {
    /// Trocadas com as do AppKit: aqui dentro, o mesmo nome chama a original.
    @objc func watchedLayout(_ needed: Bool) {
        watchedLayout(needed)
        if needed { LayoutWatch.count(self, .layout) }
    }

    @objc func watchedConstraints(_ needed: Bool) {
        watchedConstraints(needed)
        if needed { LayoutWatch.count(self, .constraints) }
    }
}
#endif
