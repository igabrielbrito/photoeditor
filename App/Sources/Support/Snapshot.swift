import AppKit
import Foundation

/// `--snapshot <arquivo.png>`: alguns segundos depois de abrir, salva uma
/// imagem da janela (e das folhas abertas) e encerra o app. Usado pelo CI
/// para gerar capturas de tela de cada tela no modo demonstração.
@MainActor
enum Snapshot {
    static func scheduleIfRequested() {
        guard let path = AppInfo.argument("--snapshot") else { return }
        let delay = Double(AppInfo.argument("--snapshot-delay") ?? "") ?? 6
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            capture(to: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
        }
    }

    private static func capture(to url: URL) {
        let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 300 && $0.frame.height > 200 }
        guard let main = windows.first(where: { $0.attachedSheet != nil }) ?? windows.max(by: { $0.frame.width < $1.frame.width }) else {
            // Diagnóstico para o CI: nenhuma janela visível.
            let report = NSApp.windows.map { "\($0.className) visível=\($0.isVisible) \($0.frame)" }.joined(separator: "\n")
            try? ("Nenhuma janela para capturar\n" + report).write(to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
            return
        }
        main.makeKeyAndOrderFront(nil)
        if let screen = main.screen ?? NSScreen.main {
            main.setFrame(screen.visibleFrame, display: true)
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        }

        // Captura do sistema (com os materiais de vidro como aparecem na tela).
        let system = url.deletingPathExtension().appendingPathExtension("screen.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-R\(Int(main.frame.minX)),\(Int(screenHeight - main.frame.maxY)),\(Int(main.frame.width)),\(Int(main.frame.height))", system.path]
        if (try? process.run()) != nil {
            // Sem permissão de gravação de tela o comando pode travar: limite de 5 s.
            let deadline = Date().addingTimeInterval(5)
            while process.isRunning && Date() < deadline { usleep(100_000) }
            if process.isRunning { process.terminate() }
        }

        // Renderização própria (funciona mesmo sem permissão de gravação de tela).
        render(main, to: url)
        if let sheet = main.attachedSheet {
            render(sheet, to: url.deletingPathExtension().appendingPathExtension("sheet.png"))
        }
    }

    private static var screenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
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
