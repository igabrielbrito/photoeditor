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
    /// Como a janela e a barra estavam a cada pedido.
    private static var states: [String] = []

    /// A janela, a parte livre dela e cada item da barra (✗ = não coube).
    static func state(of window: NSWindow) -> String {
        let bar = window.toolbar, shown = bar?.visibleItems ?? []
        let items = (bar?.items ?? []).map { item in
            "\(item.itemIdentifier.rawValue.suffix(5))\(shown.contains { $0 === item } ? "" : "✗")\(item.view.map { " \(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "")"
        }
        return "\(Int(window.frame.width))×\(Int(window.frame.height)), topo \(Int(window.contentView?.safeAreaInsets.top ?? 0)), mínimo \(Int(window.contentMinSize.width))×\(Int(window.contentMinSize.height)), barra: \(items.joined(separator: " | "))"
    }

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

    fileprivate static func trade(_ original: Selector, _ watched: Selector, in type: AnyClass = NSView.self) {
        guard let original = class_getInstanceMethod(type, original),
              let watched = class_getInstanceMethod(NSView.self, watched) else { return }
        method_exchangeImplementations(original, watched)
    }

    fileprivate static func count(_ view: NSView, _ request: Request) {
        let part = Part(view: ObjectIdentifier(view), request: request)
        let times = (asked[part] ?? 0) + 1
        asked[part] = times
        guard times > 12, let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.frame.width > 300 }) else { return }
        let now = state(of: window)
        if states.last != now { states.append(now) }
        if times == 30 { tell(view, request) }
    }

    private static func tell(_ view: NSView, _ request: Request) {
        let path = sequence(first: view, next: { $0.superview }).prefix(9)
            .map { "\(String(describing: type(of: $0)).prefix(80)) \(Int($0.frame.width))×\(Int($0.frame.height))" }
            .joined(separator: " < ")
        guard told.count < 8, told.insert(request.rawValue + path).inserted else { return }
        note?("laço: \(request.rawValue) \(path)")
        states.suffix(12).forEach { note?("   estado: \($0)") }
        states = []
        calls(34).split(separator: "\n").forEach { note?("   \($0)") }
    }

    /// De onde veio o pedido, uma função por linha.
    fileprivate static func calls(_ count: Int) -> String {
        Thread.callStackSymbols.dropFirst(4).prefix(count).compactMap { line -> String? in
            // "12  AppKit   0x00000001982b00e4 -[NSWindow …] + 1732"
            let words = line.split(separator: " ")
            guard let address = words.firstIndex(where: { $0.hasPrefix("0x") }), address > 0 else { return nil }
            return "\(words[1..<address].joined(separator: " ")) \(words[(address + 1)...].joined(separator: " ").prefix(170))"
        }.joined(separator: "\n")
    }
}

/// EXPERIÊNCIA: quem muda a rolagem de repente, e por qual caminho.
@MainActor
enum ScrollWatch {
    private static var note: ((String) -> Void)?

    static func start(_ note: @escaping (String) -> Void) {
        self.note = note
        LayoutWatch.trade(#selector(NSView.setBoundsOrigin(_:)), #selector(NSView.watchedOrigin(_:)), in: NSClipView.self)
    }

    fileprivate static func moved(_ view: NSView, from old: CGFloat) {
        guard abs(view.bounds.minY - old) > 3000 else { return }
        note?("salto de \(Int(old)) para \(Int(view.bounds.minY)): \(LayoutWatch.calls(26))")
    }
}

private extension NSView {
    @objc func watchedOrigin(_ origin: NSPoint) {
        let old = bounds.minY
        watchedOrigin(origin)
        if self is NSClipView { ScrollWatch.moved(self, from: old) }
    }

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
