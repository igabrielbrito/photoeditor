import AppKit
import PhotoEditorCore
import SwiftUI

@main
struct PhotoEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window(AppInfo.displayName, id: "main") {
            RootView()
                .environment(model)
                .environmentObject(model.preferences)
                .frame(minWidth: 940, minHeight: 600)
                .task { model.start() }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Importar pasta…") { model.requestImportFromFolder() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }
            CommandGroup(after: .sidebar) {
                Button("Início") { model.selection = .home }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Perfis") { model.selection = .profiles }
                    .keyboardShortcut("2", modifiers: .command)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .environmentObject(model.preferences)
        }

        MenuBarExtra {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
                .task { model.start() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Fechar a janela não encerra o app: ele continua no menu para avisar
    /// quando um cartão for conectado.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// Ícone na barra de menus. Fica sempre ativo, então é ele que traz a janela
/// de volta quando um cartão é conectado com a janela fechada.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let running = model.jobs.values.contains(where: \.isRunning)
        Image(systemName: running ? "camera.aperture" : "camera")
            .onChange(of: model.cardInsertions) {
                guard model.preferences.showWindowOnCard else { return }
                openWindow(id: "main")
                NSApp.activate()
            }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(model.sessions.filter { model.jobs[$0.id]?.isRunning == true }) { session in
            if let job = model.jobs[session.id] {
                Text("\(session.eventName): \(job.title)")
            }
        }
        if model.cards.isEmpty {
            Text("Nenhum cartão conectado")
        } else {
            ForEach(model.cards) { card in
                Button("Importar \(card.name)…") {
                    show()
                    model.requestImport(card: card)
                }
            }
        }
        Divider()
        Button("Abrir \(AppInfo.displayName)") { show() }
            .keyboardShortcut("o")
        SettingsLink { Text("Ajustes…") }
            .keyboardShortcut(",")
        Divider()
        Button("Encerrar") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate()
    }
}
