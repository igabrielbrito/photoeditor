// EXPERIÊNCIA: uma janela sem nada do app, para saber se ela também fecha
// sozinha quando muda de tamanho pelo canto (o mesmo vaivém do WindowTest).
// Uso: janela-minima <swiftui|swiftui-sem-barra|appkit> <anotações> <pasta das mãos> <viagens>

import AppKit
import SwiftUI

let mode = CommandLine.arguments[1], notes = CommandLine.arguments[2]
let hands = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true), trips = Int(CommandLine.arguments[4]) ?? 20

func note(_ text: String) {
    guard let file = FileHandle(forWritingAtPath: notes) else { return }
    _ = try? file.seekToEnd()
    file.write(Data((text + "\n").utf8))
}

@MainActor var asked = 0
@MainActor func done() -> Int { Int((try? String(contentsOf: hands.appendingPathComponent("feito.txt"), encoding: .utf8)) ?? "") ?? 0 }

@MainActor func move(_ orders: String...) async {
    let path = hands.appendingPathComponent("ordens.txt").path
    if !FileManager.default.fileExists(atPath: path) { _ = FileManager.default.createFile(atPath: path, contents: nil) }
    guard let file = FileHandle(forWritingAtPath: path) else { return }
    _ = try? file.seekToEnd()
    file.write(Data(orders.map { $0 + "\n" }.joined().utf8))
    try? file.close()
    asked += orders.count
    for _ in 0..<2000 where done() < asked { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor func drag() async {
    try? await Task.sleep(for: .seconds(2))
    asked = done()
    guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }), let screen = window.screen else { note("sem janela"); exit(2) }
    window.setFrame(screen.visibleFrame.insetBy(dx: 20, dy: 20), display: true)
    try? await Task.sleep(for: .milliseconds(400))
    let corner = CGPoint(x: window.frame.maxX - 2, y: screen.frame.maxY - window.frame.minY - 2)
    await move("ir \(Int(corner.x)) \(Int(corner.y))")
    try? await Task.sleep(for: .milliseconds(200))
    for trip in 0..<trips {
        let milliseconds = [900, 300, 500, 200][trip % 4]
        await move("arrastar \(Int(700 - window.frame.width)) \(Int(450 - window.frame.height)) \(milliseconds)")
        try? await Task.sleep(for: .milliseconds(200))
        note("viagem \(trip + 1): \(Int(window.frame.width))×\(Int(window.frame.height))")
        let end = CGPoint(x: window.frame.maxX - 2, y: screen.frame.maxY - window.frame.minY - 2)
        await move("ir \(Int(end.x)) \(Int(end.y))", "arrastar \(Int(corner.x - end.x)) \(Int(corner.y - end.y)) \(milliseconds)")
        try? await Task.sleep(for: .milliseconds(200))
        note("e de volta: \(Int(window.frame.width))×\(Int(window.frame.height))")
    }
    note("fim")
    exit(0)
}

struct Minima: App {
    var body: some Scene {
        WindowGroup {
            Color.black
                .frame(minWidth: 900, minHeight: 600)
                .navigationTitle("Janela")
                .toolbar {
                    if mode == "swiftui" {
                        ToolbarItem { Button("Um", systemImage: "star") {} }
                        ToolbarItem { Button("Dois", systemImage: "heart") {} }
                        ToolbarSpacer(.fixed)
                        ToolbarItem { Button("Pronto") {}.buttonStyle(.glassProminent) }
                    }
                }
                .task { await drag() }
        }
        .windowResizability(.contentMinSize)
    }
}

final class Bar: NSObject, NSToolbarDelegate {
    let names = ["star", "heart", "checkmark"].map { NSToolbarItem.Identifier($0) }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { names }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { names }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier name: NSToolbarItem.Identifier, willBeInsertedIntoToolbar inserted: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: name)
        item.image = NSImage(systemSymbolName: name.rawValue, accessibilityDescription: nil)
        item.isBordered = true
        return item
    }
}

@main @MainActor
enum Program {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        note("abriu")
        guard mode == "appkit" else {
            DispatchQueue.main.async { NSApplication.shared.activate() }
            return Minima.main()
        }
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1200, height: 800), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        let bar = Bar(), toolbar = NSToolbar(identifier: "barra")
        toolbar.delegate = bar
        window.title = "Janela"
        window.toolbar = toolbar
        window.contentMinSize = NSSize(width: 900, height: 600)
        window.makeKeyAndOrderFront(nil)
        app.activate()
        Task { await drag() }
        withExtendedLifetime(bar) { app.run() }
    }
}
