import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

@main
struct PhotoEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.live

    init() {
        TipsSetup.configure()
    }

    var body: some Scene {
        Window(AppInfo.displayName, id: "main") {
            RootView()
                .environment(model)
                .environment(model.preferences)
                .frame(minWidth: 960, minHeight: 620)
                .task { Launch.run(model) }
        }
        .defaultSize(width: 1320, height: 860)
        .commands { AppCommands(model: model) }

        WindowGroup("Revisão", id: "review", for: UUID.self) { $sessionID in
            if let sessionID {
                ReviewWindow(sessionID: sessionID)
                    .environment(model)
                    .environment(model.preferences)
                    .frame(minWidth: 900, minHeight: 600)
            }
        }
        .defaultSize(width: 1440, height: 940)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        Window("Prévia da Análise", id: "analysis-preview") {
            AnalysisPreviewView()
                .environment(model)
                .environment(model.preferences)
        }
        .defaultSize(width: 1040, height: 720)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(model)
                .environment(model.preferences)
        }

        MenuBarExtra {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
                .task { Launch.run(model) }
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

    /// Só pergunta se ainda há fotos que não saíram do cartão: a análise é
    /// salva enquanto acontece e continua de onde parou.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Updater.shared.isRelaunching, !AppInfo.isDemo, let left = AppModel.live.photosLeftToCopy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Encerrar no meio da cópia?"
        alert.informativeText = (left > 0 ? "\(Format.photos(left)) ainda não \(left == 1 ? "foi copiada" : "foram copiadas")." : "As fotos ainda estão sendo copiadas.")
            + " Elas continuam no cartão, e dá para importar o resto depois."
        alert.addButton(withTitle: "Continuar Copiando")
        alert.addButton(withTitle: "Encerrar").hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

// MARK: - Menus

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton(model: model)
        }
        CommandGroup(replacing: .undoRedo) {
            UndoCommands(model: model)
        }
        CommandGroup(replacing: .help) {
            Button("Salvar Diagnóstico…", systemImage: "stethoscope") { model.chooseWhereToSaveDiagnostics() }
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

/// Desfazer e Refazer, com o nome do que vai voltar. Enquanto você digita num
/// campo, os dois valem para o texto.
struct UndoCommands: View {
    let model: AppModel

    var body: some View {
        Button(model.undoName.map { "Desfazer \($0)" } ?? "Desfazer", systemImage: "arrow.uturn.backward") {
            if let field = Self.textUndo {
                if field.canUndo { field.undo() } else { NSSound.beep() }
            } else {
                model.undo()
            }
        }
        .keyboardShortcut("z", modifiers: .command)
        Button(model.redoName.map { "Refazer \($0)" } ?? "Refazer", systemImage: "arrow.uturn.forward") {
            if let field = Self.textUndo {
                if field.canRedo { field.redo() } else { NSSound.beep() }
            } else {
                model.redo()
            }
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
    }

    /// O desfazer do campo de texto em uso, se houver um.
    private static var textUndo: UndoManager? {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.isEditable else { return nil }
        return text.undoManager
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
