import AppKit
import PhotoEditorCore
import SwiftUI

@main
struct PhotoEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    init() {
        TipsSetup.configure()
    }

    var body: some Scene {
        Window(AppInfo.displayName, id: "main") {
            RootView()
                .environment(model)
                .environmentObject(model.preferences)
                .frame(minWidth: 960, minHeight: 620)
                .task { model.start() }
        }
        .defaultSize(width: 1320, height: 860)
        .commands { AppCommands(model: model) }

        WindowGroup("Revisão", id: "review", for: UUID.self) { $sessionID in
            if let sessionID {
                ReviewWindow(sessionID: sessionID)
                    .environment(model)
                    .environmentObject(model.preferences)
                    .frame(minWidth: 900, minHeight: 600)
            }
        }
        .defaultSize(width: 1440, height: 940)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        Window("Prévia da Análise", id: "analysis-preview") {
            AnalysisPreviewView()
                .environment(model)
                .environmentObject(model.preferences)
        }
        .defaultSize(width: 1040, height: 720)
        .windowResizability(.contentMinSize)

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
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppInfo.isDemo {
            Snapshot.applyAppearanceIfRequested()
            NSApp.activate()
        }
        Snapshot.scheduleIfRequested()
    }

    /// Fechar a janela não encerra o app: ele continua no menu para avisar
    /// quando um cartão for conectado.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

// MARK: - Menus

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton(model: model)
        }
        CommandGroup(replacing: .newItem) {
            ForEach(model.cards) { card in
                Button("Importar \(card.name)…", systemImage: "sdcard") { model.requestImport(card: card) }
            }
            Button("Importar Pasta…", systemImage: "folder.badge.plus") { model.requestImportFromFolder() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            Button("Aumentar Miniaturas") { ThumbnailZoom.step(1) }
                .keyboardShortcut("+", modifiers: .command)
            Button("Diminuir Miniaturas") { ThumbnailZoom.step(-1) }
                .keyboardShortcut("-", modifiers: .command)
            Divider()
        }
        CommandGroup(before: .sidebar) {
            Button("Início", systemImage: "house") { model.selection = .home }
                .keyboardShortcut("1", modifiers: .command)
            Button("Perfis", systemImage: "slider.horizontal.3") { model.selection = .profiles }
                .keyboardShortcut("2", modifiers: .command)
            Divider()
        }
    }
}

/// "Verificar Atualizações…": traz a janela principal, onde aparece a folha da atualização.
struct CheckForUpdatesButton: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Verificar Atualizações…") {
            openWindow(id: "main")
            NSApp.activate()
            Task { await model.updater.check(userInitiated: true) }
        }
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
            .task {
                // Garante a janela principal ao abrir o app (o ícone do menu
                // está sempre ativo, então é daqui que dá para abri-la).
                try? await Task.sleep(for: .milliseconds(400))
                let hasMainWindow = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
                if !hasMainWindow {
                    openWindow(id: "main")
                    NSApp.activate()
                }
            }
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
        let running = model.sessions.filter { model.jobs[$0.id]?.isRunning == true }
        if !running.isEmpty {
            Section("Em andamento") {
                ForEach(running) { session in
                    if let job = model.jobs[session.id] {
                        Button("\(session.eventName): \(job.title)", systemImage: "hourglass") {
                            model.selection = .session(session.id)
                            show()
                        }
                    }
                }
            }
        }
        Section {
            if model.cards.isEmpty {
                Button("Nenhum cartão conectado", systemImage: "sdcard") {}
                    .disabled(true)
            } else {
                ForEach(model.cards) { card in
                    Button("Importar \(card.name)…", systemImage: "sdcard") {
                        show()
                        model.requestImport(card: card)
                    }
                }
            }
        }
        Section {
            Button("Abrir \(AppInfo.displayName)", systemImage: "macwindow") { show() }
                .keyboardShortcut("o")
            SettingsLink {
                Label("Ajustes…", systemImage: "gearshape")
            }
            .keyboardShortcut(",")
        }
        Section {
            Button("Encerrar \(AppInfo.displayName)", systemImage: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate()
    }
}
