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
        trade(NSSelectorFromString("_postWindowNeedsLayout"), #selector(NSWindow.watchedPostLayout), in: NSWindow.self)
        trade(NSSelectorFromString("_postWindowNeedsUpdateConstraints"), #selector(NSWindow.watchedPostConstraints), in: NSWindow.self)
        trade(NSSelectorFromString("_layoutViewTree"), #selector(NSWindow.watchedLayoutTree), in: NSWindow.self)
        trade(#selector(NSWindow.updateConstraintsIfNeeded), #selector(NSWindow.watchedUpdateConstraints), in: NSWindow.self)
        NSSetUncaughtExceptionHandler { _ in MainActor.assumeIsolated { LayoutWatch.openBox() } }
        // Todo erro do macOS passa por aqui, até o que ele mesmo engole.
        nextWatcher = objc_setExceptionPreprocessor { exception in
            LayoutWatch.thrown(exception)
            return LayoutWatch.nextWatcher?(exception) ?? exception
        }
        // Cada volta do app começa do zero.
        let turn = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeTimers.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated {
                asked.removeAll(keepingCapacity: true)
                mark("volta")
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), turn, .commonModes)
    }

    fileprivate static func trade(_ original: Selector, _ watched: Selector, in type: AnyClass = NSView.self) {
        guard let original = class_getInstanceMethod(type, original),
              let watched = class_getInstanceMethod(type, watched) else { return note?("sem \(watched)") ?? () }
        method_exchangeImplementations(original, watched)
    }

    fileprivate static func count(_ view: NSView, _ request: Request) {
        if window != nil, view.window == nil || view.window === window {
            mark("\(request == .layout ? "arrumar" : "medir")(\(name(view)))", calls: Thread.callStackReturnAddresses)
        }
        let part = Part(view: ObjectIdentifier(view), request: request)
        let times = (asked[part] ?? 0) + 1
        asked[part] = times
        guard times > 12, let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.frame.width > 300 }) else { return }
        let now = state(of: window)
        if states.last != now { states.append(now) }
        if times == 30 { tell(view, request) }
    }

    // MARK: Caixa-preta

    /// A janela do teste.
    static weak var window: NSWindow?
    private static var box: [String] = []
    private static var callers: [(String, [NSNumber])] = []

    private static func name(_ view: NSView) -> String {
        "\(String(describing: type(of: view)).prefix(22)) \(Int(view.frame.width))×\(Int(view.frame.height))"
    }

    static func mark(_ event: String, calls: [NSNumber] = []) {
        guard window != nil else { return }
        if box.count > 4000 { box.removeFirst(2000) }
        box.append(event)
        guard !calls.isEmpty else { return }
        if callers.count > 200 { callers.removeFirst(100) }
        callers.append((event, calls))
    }

    nonisolated(unsafe) private static var nextWatcher: objc_exception_preprocessor?
    nonisolated(unsafe) private static var errors: [(String, [NSNumber])] = []
    nonisolated(unsafe) private(set) static var errorCount = 0
    private static var opened = false

    nonisolated private static func thrown(_ exception: Any) {
        let what = (exception as? NSException).map { "\($0.name.rawValue): \($0.reason ?? "")" } ?? "\(exception)"
        errorCount += 1
        if errors.count < 6 { errors.append((what, Thread.callStackReturnAddresses)) }
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated {
            mark("ERRO \(errorCount)")
            if what.contains("has been marked as needing another") { openBox() }
        }
    }

    /// As vistas que continuam esperando, com a janela já parada.
    static func waiting(in window: NSWindow) -> String {
        guard let frame = window.contentView?.superview else { return "" }
        var waiting: [String] = []
        func visit(_ view: NSView) {
            if view.needsLayout || view.needsUpdateConstraints { waiting.append(name(view)) }
            view.subviews.forEach(visit)
        }
        visit(frame)
        return waiting.isEmpty ? "" : ", ESPERANDO \(waiting.count): \(waiting.prefix(4).joined(separator: " | "))"
    }

    /// O macOS vai fechar o app: quem ainda pede para ser arrumado, e tudo o que
    /// a janela fez por último.
    private static func openBox() {
        guard !opened else { return }
        opened = true
        for (index, error) in errors.enumerated() {
            note?("caixa: erro \(index + 1) de \(errorCount): \(error.0.replacingOccurrences(of: "\n", with: " ").prefix(700))")
            error.1.dropFirst(2).prefix(60).forEach { note?("caixa:     \(function(at: $0.uintValue))") }
        }
        guard let window, let frame = window.contentView?.superview else { return }
        var count = 0, waiting: [String] = []
        func visit(_ view: NSView) {
            count += 1
            if view.needsLayout || view.needsUpdateConstraints { waiting.append("\(name(view))\(view.needsLayout ? " arrumar" : "")\(view.needsUpdateConstraints ? " medir" : "")") }
            view.subviews.forEach(visit)
        }
        visit(frame)
        note?("caixa: \(count) vistas em \(Int(window.frame.width))×\(Int(window.frame.height)); esperando: \(waiting.joined(separator: " | "))")
        // O que se repete aparece duas vezes, com quantas foram.
        var events: [String] = [], repeated = 0
        for event in box {
            events.append(event)
            let period = (1...10).first { period in
                events.count >= 3 * period && events.suffix(period).elementsEqual(events.dropLast(period).suffix(period))
                    && events.suffix(period).elementsEqual(events.dropLast(2 * period).suffix(period))
            }
            if let period {
                events.removeLast(period)
                repeated += 1
            } else if repeated > 0, events.count > 1 {
                events[events.count - 2] += " (e mais \(repeated) vezes)"
                repeated = 0
            }
        }
        if repeated > 0 { events.append("(e mais \(repeated) vezes)") }
        events = events.suffix(200)
        for start in stride(from: 0, to: events.count, by: 12) { note?("caixa: " + events[start..<min(start + 12, events.count)].joined(separator: " · ")) }
        var seen: Set<String> = []
        for (event, calls) in callers.reversed() where seen.count < 6 && seen.insert(event).inserted {
            note?("caixa: quem pediu \(event)")
            calls.dropFirst(3).prefix(30).forEach { note?("caixa:     \(function(at: $0.uintValue))") }
        }
    }

    private static func function(at address: UInt) -> String {
        var info = Dl_info()
        guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0 else { return "?" }
        let file = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? ""
        return "\(file) \(info.dli_sname.map { String(cString: $0) }?.prefix(170) ?? "?")"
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

private extension NSWindow {
    private func mark(_ event: String) { if self === LayoutWatch.window { LayoutWatch.mark(event) } }

    @objc func watchedPostLayout() {
        mark("PEDE-ARRUMAR")
        watchedPostLayout()
    }

    @objc func watchedPostConstraints() {
        mark("PEDE-MEDIR")
        watchedPostConstraints()
    }

    @objc func watchedLayoutTree() {
        mark("ARRUMA{")
        watchedLayoutTree()
        mark("}")
    }

    @objc func watchedUpdateConstraints() {
        mark("MEDE{")
        watchedUpdateConstraints()
        mark("}")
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
