#if DEMO
import AppKit
import Foundation

/// `--snapshot <arquivo.png>`: quando a tela sossega, ajusta a janela ao
/// tamanho da tela, salva uma renderização própria dela (e das folhas
/// abertas), avisa o CI (`<arquivo>.ready`) para tirar a foto da tela com o
/// vidro de verdade e, quando o CI responde (`<arquivo>.done`), fecha.
/// `--window 1512x945` usa esse tamanho de janela em vez do tamanho da tela, e
/// `--snapshot-delay 6` espera esses segundos, para o que não para de mexer.
@MainActor
enum Snapshot {
    static func scheduleIfRequested() {
        guard let path = AppInfo.argument("--snapshot") else { return }
        let delay = Double(AppInfo.argument("--snapshot-delay") ?? "")
        // Cada espera devolve a vez ao app: com a janela em outro tamanho, a
        // barra se ajusta e as miniaturas novas carregam, como no uso normal.
        Task {
            if let delay { try? await Task.sleep(for: .seconds(delay)) } else { await settle(from: 3, to: 9) }
            let url = URL(fileURLWithPath: path)
            await capture(to: url)
            await waitForCI(url)
            exit(0)
        }
    }

    /// Espera o app parar de trabalhar: meio segundo seguido atendendo na hora.
    /// - Parameters: o tempo mínimo e o máximo, em segundos.
    private static func settle(from minimum: Double, to maximum: Double) async {
        let start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(minimum))
        var calm = 0
        while calm < 10, ContinuousClock.now - start < .seconds(maximum) {
            let asked = ContinuousClock.now
            try? await Task.sleep(for: .milliseconds(50))
            calm = ContinuousClock.now - asked < .milliseconds(80) ? calm + 1 : 0
        }
    }

    /// `--appearance dark|light` (só no modo demonstração).
    static func applyAppearanceIfRequested() {
        switch AppInfo.argument("--appearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    private static var windows: [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.frame.width > 300 && $0.frame.height > 200 }
    }

    private static func capture(to url: URL) async {
        // Ajustes e atalhos abrem depois da principal.
        for _ in 0..<50 where Demo.opensWindow && windows.count < 2 { try? await Task.sleep(for: .milliseconds(100)) }
        let windows = windows
        // A janela da revisão, quando aberta, é o que a captura quer mostrar.
        let review = windows.first(where: { $0.title.hasPrefix("Revisão") })
        let main = review ?? windows.first(where: { $0.attachedSheet != nil }) ?? windows.max(by: { $0.frame.width < $1.frame.width })
        // Ajustes e atalhos têm janela própria, na frente da principal.
        if Demo.opensWindow, let front = windows.filter({ $0 !== main }).max(by: { $0.frame.width < $1.frame.width }) {
            front.makeKeyAndOrderFront(nil)
            await settle(from: 0.7, to: 3)
            render(front, to: url)
            return
        }
        guard let main else {
            // Diagnóstico para o CI: nenhuma janela visível.
            let report = NSApp.windows.map { "\($0.className) visível=\($0.isVisible) \($0.frame)" }.joined(separator: "\n")
            try? ("Nenhuma janela para capturar\n" + report).write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
            return
        }
        main.makeKeyAndOrderFront(nil)
        if let screen = main.screen ?? NSScreen.main {
            main.setFrame(requestedFrame(in: screen) ?? screen.visibleFrame, display: true)
        }
        await settle(from: 1, to: 5)

        render(main, to: url)
        if let sheet = main.attachedSheet {
            render(sheet, to: url.deletingPathExtension().appendingPathExtension("sheet.png"))
        }
    }

    /// No alto da tela, à esquerda (numa tela menor que a janela, é a parte que aparece).
    private static func requestedFrame(in screen: NSScreen) -> NSRect? {
        let numbers = (AppInfo.argument("--window") ?? "").split(separator: "x").compactMap { Double($0) }
        guard numbers.count == 2 else { return nil }
        let area = screen.visibleFrame
        return NSRect(x: area.minX, y: area.maxY - numbers[1], width: numbers[0], height: numbers[1])
    }

    private static func waitForCI(_ url: URL) async {
        let ready = URL(fileURLWithPath: url.path + ".ready")
        let done = URL(fileURLWithPath: url.path + ".done")
        FileManager.default.createFile(atPath: ready.path, contents: Data())
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline && !FileManager.default.fileExists(atPath: done.path) {
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? FileManager.default.removeItem(at: ready)
        try? FileManager.default.removeItem(at: done)
    }

    private static func render(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: representation)
        if let data = representation.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }
}
#endif
