#if DEMO
import AppKit
import Foundation
import PhotoEditorModel
import SwiftUI

/// `--window-test <arquivo>`: mexe na janela principal como uma pessoa mexeria
/// (tamanhos, barra lateral, painel, laterais arrastadas até o limite, avisos
/// aparecendo e sumindo) e anota cada passo no arquivo.
///
/// Quando a largura mínima de uma coluna depende do que a tela mostra, as
/// colunas podem disputar espaço sem parar, e o macOS derruba o app. Se isso
/// acontecer, o arquivo não termina com "fim", e o CI não publica o build
/// (`scripts/janelas.sh`).
@MainActor
enum WindowTest {
    static func startIfRequested() {
        guard let path = AppInfo.argument("--window-test") else { return }
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        Task {
            await run { file.write(Data(($0 + "\n").utf8)) }
            exit(0)
        }
    }

    /// Do menor tamanho até uma tela grande, com passos curtos onde aperta.
    private static let widths = Array(stride(from: Columns.window, through: 1240, by: 14)) + [1280, 1360, 1440, 1512, 1600, 1920]

    private static func run(_ note: @escaping (String) -> Void) async {
        note("abriu")
        if !Demo.hides("caixa") { LayoutWatch.start(note) }
        let trips = AppInfo.argument("--drags").flatMap(Int.init)
        await wait(trips == nil ? 4000 : 2500)
        let windows = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain && $0.frame.width > 300 }
        guard let window = windows.first(where: \.isReview) ?? windows.first else {
            note("nenhuma janela")
            return
        }
        LayoutWatch.window = window
        if let trips {
            let sizes = SizeWatch(window, note)
            defer { sizes.stop() }
            note("como abriu: \(sizes.now), a partir de \(sizes.least)")
            if trips > 0 { await dragCorner(of: window, sizes, trips: trips, note) } else { await sweep(window, sizes, note) }
            note("erros do macOS: \(LayoutWatch.errorCount)")
            return note("fim")
        }
        if window.isReview {
            await resizeReview(window, note)
            return note("fim")
        }
        note("como abriu: \(columns(of: window))")
        for (sidebar, panel) in [(true, true), (true, false), (false, false), (false, true), (true, true)] {
            show(sidebar: sidebar, panel: panel)
            await wait(500)
            note("barra lateral \(sidebar ? "aberta" : "fechada"), painel \(panel ? "aberto" : "fechado")")
            for width in panel == sidebar ? widths : widths.reversed() {
                resize(window, width: width)
                await wait(30)
                note("\(Int(width)): \(columns(of: window))")
            }
        }
        for width in [Columns.window, 1280] {
            resize(window, width: width)
            await wait(200)
            note("arrastando as laterais em \(Int(width))")
            await dragEdges(of: window, note)
            await dragPanel()
            note("avisos em \(Int(width))")
            await changeNotices()
        }
        for height in [640.0, 700, 860, 1000] {
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 1100, height: height)), display: true)
            await wait(100)
        }
        note("fim")
    }

    /// A janela de revisão: não tem colunas, só a foto e a tira de miniaturas.
    /// Abre com a ajuda por cima, como na primeira vez, e passa pelos tamanhos
    /// assim; depois é a vez do mouse, que fecha a ajuda, e dos tamanhos de novo.
    private static func resizeReview(_ window: NSWindow, _ note: @escaping (String) -> Void) async {
        let sizes = SizeWatch(window, note)
        defer { sizes.stop() }
        note("como abriu: \(sizes.now), a partir de \(sizes.least)")
        await everySize(of: window, sizes, note)
        await dragCorner(of: window, sizes, note)
        await everySize(of: window, sizes, note)
    }

    private static func everySize(of window: NSWindow, _ sizes: SizeWatch, _ note: (String) -> Void) async {
        note("a ajuda está \(window.childWindows?.isEmpty == false ? "aberta" : "fechada")")
        for width in Array(stride(from: 900.0, through: 1400, by: 20)) + [1512, 1600, 1920] {
            resize(window, width: width)
            await wait(30)
            note("\(Int(width)): \(sizes.taken())")
        }
        for height in stride(from: 1000.0, through: 600, by: -40) {
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 960, height: height)), display: true)
            await wait(30)
            note("altura \(Int(height)): \(sizes.taken())")
        }
    }

    /// Pelo canto, como uma pessoa: além do menor tamanho e de volta.
    private static func dragCorner(of window: NSWindow, _ sizes: SizeWatch, trips: Int = 2, _ note: (String) -> Void) async {
        guard let hands = await TestHands(), let screen = window.screen else { return }
        window.setFrame(screen.visibleFrame.insetBy(dx: 20, dy: 20), display: true)
        await wait(400)
        let corner = CGPoint(x: window.frame.maxX - 2, y: screen.frame.maxY - window.frame.minY - 2)
        await hands.move("ir \(Int(corner.x)) \(Int(corner.y))")
        await wait(200)
        for trip in 0..<trips {
            let milliseconds = [900, 300, 500, 200][trip % 4]
            await hands.move("arrastar \(Int(700 - window.frame.width)) \(Int(450 - window.frame.height)) \(milliseconds)")
            await wait(200)
            note("pelo canto, até o menor: \(sizes.taken())\(LayoutWatch.waiting(in: window))")
            if trip == 0 { note("no menor: \(LayoutWatch.state(of: window))") }
            let end = CGPoint(x: window.frame.maxX - 2, y: screen.frame.maxY - window.frame.minY - 2)
            await hands.move("ir \(Int(end.x)) \(Int(end.y))", "arrastar \(Int(corner.x - end.x)) \(Int(corner.y - end.y)) \(milliseconds)")
            await wait(200)
            note("e de volta: \(sizes.taken())\(LayoutWatch.waiting(in: window))")
            if trip == 0 { note("no maior: \(LayoutWatch.state(of: window))") }
        }
    }

    /// Todos os tamanhos, de um em um ponto.
    private static func sweep(_ window: NSWindow, _ sizes: SizeWatch, _ note: (String) -> Void) async {
        note("a ajuda está \(window.childWindows?.isEmpty == false ? "aberta" : "fechada")")
        let origin = NSPoint(x: 20, y: 60)
        for width in Array(stride(from: 900.0, through: 1880, by: 1)) {
            window.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: 800)), display: true)
            await wait(8)
            if Int(width) % 98 == 0 { note("\(Int(width)): \(sizes.taken())") }
        }
        for height in stride(from: 931.0, through: 640, by: -1) {
            window.setFrame(NSRect(origin: origin, size: NSSize(width: 1512, height: height)), display: true)
            await wait(8)
            if Int(height) % 49 == 0 { note("altura \(Int(height)): \(sizes.taken())") }
        }
    }

    // MARK: - Passos

    private static func resize(_ window: NSWindow, width: Double) {
        window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: width, height: window.frame.height)), display: true)
    }

    private static func show(sidebar: Bool, panel: Bool) {
        UserDefaults.standard.set(panel, forKey: EventScreen.panelKey)
        let isOpen = splitViews.lazy.compactMap(items).first?.first?.isCollapsed != true
        if sidebar != isOpen { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) }
    }

    /// Cada divisor de um lado ao outro, além do que ele aceita, aos poucos.
    private static func dragEdges(of window: NSWindow, _ note: (String) -> Void) async {
        for split in splitViews where split.isVertical {
            for divider in 0..<max(0, split.arrangedSubviews.count - 1) {
                let start = split.arrangedSubviews[divider].frame.maxX
                for target in [start + 260, start - 260, start] {
                    var position = split.arrangedSubviews[divider].frame.maxX
                    while abs(position - target) > 1 {
                        position += max(-20, min(20, target - position))
                        split.setPosition(position, ofDividerAt: divider)
                        await wait(16)
                    }
                    note("divisor \(divider + 1) até \(Int(target)): \(columns(of: window))")
                }
            }
        }
    }

    /// A borda do painel, de um limite ao outro.
    private static func dragPanel() async {
        let widths = Array(stride(from: Columns.panel.lowerBound, through: Columns.panel.upperBound, by: 10))
        for width in widths + widths.reversed() {
            UserDefaults.standard.set(width, forKey: PanelWidth.key)
            await wait(16)
        }
        UserDefaults.standard.removeObject(forKey: PanelWidth.key)
        await wait(200)
    }

    /// Avisos que aparecem, crescem e somem, com a animação de verdade.
    private static func changeNotices() async {
        let model = AppModel.shared
        guard case let .session(id)? = model.selection else { return }
        let before = (model.cloudOnly[id], model.lightroomEdits[id])
        for step in 0..<8 {
            model.cloudOnly[id] = step.isMultiple(of: 2) ? nil : 1200 + step
            model.lightroomEdits[id] = step % 4 < 2 ? nil : 12
            await wait(step < 4 ? 400 : 90)
        }
        (model.cloudOnly[id], model.lightroomEdits[id]) = before
        await wait(400)
    }

    private static func wait(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    // MARK: - Medidas

    private static var splitViews: [NSSplitView] {
        var found: [NSSplitView] = []
        func visit(_ view: NSView) {
            if let split = view as? NSSplitView { found.append(split) }
            view.subviews.forEach(visit)
        }
        NSApp.windows.filter(\.canBecomeMain).compactMap(\.contentView).forEach(visit)
        return found
    }

    private static func items(of split: NSSplitView) -> [NSSplitViewItem]? {
        (split.delegate as? NSSplitViewController)?.splitViewItems
    }

    /// "240 (210 a 300) | 514 (300 a -1, pede 300) | 270 (270 a 270)": a
    /// largura de cada coluna, o que ela aceita e o mínimo do que ela mostra.
    private static func columns(of window: NSWindow) -> String {
        let lines = splitViews.map { split -> String in
            guard let items = items(of: split) else {
                return split.arrangedSubviews.map { "\(Int($0.frame.width))" }.joined(separator: " | ")
            }
            return items.map { item in
                guard !item.isCollapsed else { return "fechada" }
                let view = item.viewController.view
                let asks = Int(minimumWidth(of: view))
                return "\(Int(view.frame.width)) (\(Int(item.minimumThickness)) a \(Int(item.maximumThickness))\(asks > 0 ? ", pede \(asks)" : ""))"
            }.joined(separator: " | ")
        }
        return "\(Int(window.frame.width)) = \(lines.joined(separator: " ‖ "))"
    }

    private static func minimumWidth(of view: NSView, depth: Int = 4) -> CGFloat {
        let own = view.constraints.filter { $0.isActive && $0.firstItem === view && $0.secondItem == nil && $0.firstAttribute == .width && $0.relation != .lessThanOrEqual }
        let inside = depth == 0 ? 0 : view.subviews.map { minimumWidth(of: $0, depth: depth - 1) }.max() ?? 0
        return max(own.map(\.constant).max() ?? 0, inside)
    }
}

/// Os tamanhos por que a janela passa. Quando ela não para de mudar, escreve na
/// hora: o macOS fecha o app logo depois.
@MainActor
private final class SizeWatch {
    private let window: NSWindow
    private let note: (String) -> Void
    private var sizes: [String] = []
    private var observer: NSObjectProtocol?

    init(_ window: NSWindow, _ note: @escaping (String) -> Void) {
        self.window = window
        self.note = note
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }
    }

    func stop() { observer.map(NotificationCenter.default.removeObserver) }

    var now: String { "\(Int(window.frame.width))×\(Int(window.frame.height))" }
    var least: String { "\(Int(window.contentMinSize.width))×\(Int(window.contentMinSize.height))" }

    /// Por onde ela passou desde a última vez (os últimos quatro).
    func taken() -> String {
        defer { sizes = [] }
        return sizes.count > 1 ? "\(now) (\(sizes.count) vezes: \(sizes.suffix(4).joined(separator: " → ")))" : now
    }

    private func changed() {
        LayoutWatch.mark("janela \(now)")
        sizes.append("\(now) em \(Int(window.frame.minX)),\(Int(window.frame.minY))")
        guard sizes.count % 60 == 0, !window.inLiveResize else { return }
        note("não para de mudar: \(sizes.suffix(6).joined(separator: " → ")), a partir de \(least)")
        note("barra: \(bar)")
    }

    private var bar: String {
        (window.toolbar?.visibleItems ?? []).map { item in
            "\(item.itemIdentifier.rawValue.suffix(24)) \(item.view.map { "\(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "-")"
        }.joined(separator: " | ")
    }
}

extension NSWindow {
    /// É a janela de revisão?
    var isReview: Bool { identifier?.rawValue.hasPrefix("review") == true }
}
#endif
