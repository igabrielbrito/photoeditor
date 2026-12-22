#if DEMO
import AppKit
import Foundation

/// `--window-test <arquivo>`: passa a janela principal por muitos tamanhos, com
/// e sem o painel e a barra lateral, e anota cada passo no arquivo.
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
    private static let widths = Array(stride(from: 960.0, through: 1240, by: 8)) + [1280, 1360, 1440, 1512, 1600, 1720, 1920]

    private static func run(_ note: (String) -> Void) async {
        note("abriu")
        await wait(4000)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && $0.frame.width > 300 }) else {
            note("nenhuma janela")
            return
        }
        note("como abriu: \(columns(of: window))")
        let corner = window.frame.origin, height = window.frame.height
        for (sidebar, panel) in [(true, true), (true, false), (false, false), (false, true)] {
            UserDefaults.standard.set(panel, forKey: EventScreen.panelKey)
            if sidebar != isSidebarOpen { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) }
            await wait(500)
            note("barra lateral \(sidebar ? "aberta" : "fechada"), painel \(panel ? "aberto" : "fechado")")
            for width in panel == sidebar ? widths : widths.reversed() {
                window.setFrame(NSRect(origin: corner, size: NSSize(width: width, height: height)), display: true)
                await wait(30)
                note("\(Int(width)): \(columns(of: window))")
            }
        }
        for height in [640.0, 700, 860, 1000] {
            window.setFrame(NSRect(origin: corner, size: NSSize(width: 1100, height: height)), display: true)
            await wait(100)
        }
        note("fim")
    }

    private static func wait(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private static var splitViews: [NSSplitView] {
        var found: [NSSplitView] = []
        func visit(_ view: NSView) {
            if let split = view as? NSSplitView { found.append(split) }
            view.subviews.forEach(visit)
        }
        NSApp.windows.filter(\.canBecomeMain).compactMap(\.contentView).forEach(visit)
        return found
    }

    private static var isSidebarOpen: Bool {
        let items = splitViews.lazy.compactMap { ($0.delegate as? NSSplitViewController)?.splitViewItems }.first ?? []
        return items.first?.isCollapsed != true
    }

    /// "240 (mín. 210) | 515 (mín. 505) | 269 (mín. 280)": a largura de cada
    /// coluna e a menor que ela aceita.
    private static func columns(of window: NSWindow) -> String {
        let lines = splitViews.map { split -> String in
            let views = (split.delegate as? NSSplitViewController)?.splitViewItems.map { $0.isCollapsed ? nil : $0.viewController.view } ?? split.arrangedSubviews
            return views.map { view in
                guard let view else { return "fechada" }
                return "\(Int(view.frame.width)) (mín. \(Int(minimumWidth(of: view))))"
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
#endif
