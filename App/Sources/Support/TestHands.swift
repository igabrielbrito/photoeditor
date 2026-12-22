#if DEMO
import AppKit

/// As mãos de quem testa: pede movimentos do ponteiro, da roda e do trackpad a
/// um programa do CI (`scripts/maos.swift`, com os pedidos explicados lá). Um
/// app não pode mexer no ponteiro sozinho.
@MainActor
final class TestHands {
    private let folder: URL
    private var asked = 0

    /// nil: ninguém está na outra ponta (`--hands <pasta>`), ou sem permissão do macOS.
    init?() async {
        guard let path = AppInfo.argument("--hands") else { return nil }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        for _ in 0..<200 where done == nil { try? await Task.sleep(for: .milliseconds(50)) }
        guard let count = Int(done ?? "") else { return nil }
        asked = count
    }

    private var done: String? { try? String(contentsOf: folder.appendingPathComponent("feito.txt"), encoding: .utf8) }

    /// Faz os movimentos, um depois do outro, e volta quando terminarem.
    func move(_ orders: String...) async {
        let file = folder.appendingPathComponent("ordens.txt")
        if !FileManager.default.fileExists(atPath: file.path) { _ = FileManager.default.createFile(atPath: file.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        _ = try? handle.seekToEnd()
        handle.write(Data(orders.map { $0 + "\n" }.joined().utf8))
        try? handle.close()
        asked += orders.count
        for _ in 0..<2000 where (Int(done ?? "") ?? 0) < asked { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Põe o ponteiro num ponto da janela, vindo de fora dela, e para.
    func place(_ point: CGPoint) async {
        await move("ir \(Int(point.x)) 2")
        try? await Task.sleep(for: .milliseconds(150))
        await move("ir \(Int(point.x)) \(Int(point.y))")
        try? await Task.sleep(for: .milliseconds(400))
    }

    /// A área da foto na janela de revisão, contada do canto de cima da tela.
    static func stage(of window: NSWindow) -> CGRect {
        let content = window.convertToScreen(window.contentLayoutRect), filmstrip = 104.0
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - content.maxY
        return CGRect(x: content.minX, y: top, width: content.width, height: content.height - filmstrip)
    }
}
#endif
