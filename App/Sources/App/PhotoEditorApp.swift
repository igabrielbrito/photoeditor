import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

@main
struct PhotoEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = AppModel.shared

    init() {
        TipsSetup.configure()
    }

    var body: some Scene {
        Window(AppInfo.displayName, id: "main") {
            RootView()
                .environment(model)
                .environment(model.preferences)
                .frame(minWidth: Columns.window, minHeight: 620)
                .modifier(MainWindowOpener())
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

        Window("Atalhos do Teclado", id: "shortcuts") {
            ShortcutsWindow()
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultPosition(.center)

        Settings {
            SettingsView()
                .environment(model)
                .environment(model.preferences)
        }

        MenuBarExtra(isInserted: Binding(get: { model.preferences.showMenuBarIcon }, set: { model.preferences.showMenuBarIcon = $0 })) {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
                .modifier(MainWindowOpener())
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEMO
        if AppInfo.isDemo {
            Snapshot.applyAppearanceIfRequested()
            NSApp.activate()
        }
        Snapshot.scheduleIfRequested()
        WindowTest.startIfRequested()
        ImportTest.startIfRequested()
        SpeedTest.startIfRequested()
        #endif
        Launch.run(.shared)
        Task {
            // Garante a janela principal ao abrir o app, mesmo que ela
            // estivesse fechada da última vez.
            try? await Task.sleep(for: .milliseconds(500))
            if !MainWindow.isOpen { MainWindow.show() }
        }
    }

    /// Fechar a janela não encerra o app: ele continua aberto para avisar
    /// quando um cartão for conectado.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Só pergunta se ainda há fotos que não saíram do cartão: a análise é
    /// salva enquanto acontece e continua de onde parou.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Updater.shared.isRelaunching, !AppInfo.isDemo, let left = AppModel.shared.photosLeftToCopy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tr("Encerrar no meio da cópia?")
        switch left {
        case ..<1: alert.informativeText = tr("As fotos ainda estão sendo copiadas. Elas continuam no cartão, e dá para importar o resto depois.")
        case 1: alert.informativeText = tr("1 foto ainda não foi copiada. Ela continua no cartão, e dá para importar depois.")
        default: alert.informativeText = tr("\(Format.photos(left)) ainda não foram copiadas. Elas continuam no cartão, e dá para importar o resto depois.")
        }
        alert.addButton(withTitle: tr("Continuar Copiando"))
        alert.addButton(withTitle: tr("Encerrar")).hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

/// A janela principal, para trazer de qualquer lugar do app.
@MainActor
enum MainWindow {
    /// Quem sabe abrir janelas (uma tela do app, enquanto alguma existe).
    static var open: (() -> Void)?
    /// Abre a revisão de um evento.
    static var review: ((UUID) -> Void)?

    static var isOpen: Bool {
        NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
    }

    static func show() {
        NSApp.activate()
        if let open {
            open()
        } else if !isOpen {
            // Como clicar no ícone do Dock: o macOS abre a janela.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        }
    }
}

/// Deixa a janela principal ao alcance de quem não é uma tela.
struct MainWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            MainWindow.open = { openWindow(id: "main") }
            MainWindow.review = { openWindow(id: "review", value: $0) }
        }
    }
}

// MARK: - Menus

struct AppCommands: Commands {
    let model: AppModel
    @FocusedValue(\.eventScreen) private var screen

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton(model: model)
        }
        CommandGroup(replacing: .undoRedo) {
            UndoCommands(model: model)
        }
        CommandGroup(replacing: .help) {
            ShortcutsButton()
            Divider()
            Button("Salvar Diagnóstico…", systemImage: "stethoscope") { model.chooseWhereToSaveDiagnostics() }
        }
        CommandMenu("Evento") {
            EventMenuItems(isMenuBar: true, model: model, screen: screen)
        }
        CommandGroup(replacing: .newItem) {
            ForEach(model.cards) { card in
                Button("Importar \(card.name)…", systemImage: "sdcard") { model.requestImport(card: card) }
            }
            Button("Importar Pasta…", systemImage: "folder.badge.plus") { model.requestImportFromFolder() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Divider()
            Button("Conferir Exportações…", systemImage: "square.and.arrow.up.on.square") {
                MainWindow.show()
                model.chooseExportsFolder()
            }
        }
        CommandGroup(after: .toolbar) {
            Toggle("Linha do Tempo", systemImage: "chart.bar.xaxis", isOn: Bindable(model.preferences).showsTimeline)
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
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
            Button("Exportações", systemImage: "square.and.arrow.up.on.square") { model.selection = .exports }
                .keyboardShortcut("3", modifiers: .command)
            Divider()
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            PanelButton(model: model, screen: screen)
        }
    }
}

private struct ShortcutsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Atalhos do Teclado", systemImage: "keyboard") { openWindow(id: "shortcuts") }
            .keyboardShortcut("?", modifiers: .command)
    }
}

/// As teclas da revisão e da grade, direto da lista que o app usa.
struct ShortcutsWindow: View {
    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Na revisão")
                    .font(.headline)
                KeyGuide(place: .review)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Nas miniaturas")
                    .font(.headline)
                KeyGuide(place: .grid)
                Text("Com ⇧, ⌘ e ⌘A você escolhe várias fotos, e a tecla vale para todas.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
            }
        }
        .padding(24)
        .fixedSize()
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

    var body: some View {
        Button("Verificar Atualizações…") {
            MainWindow.show()
            Task { await model.updater.check(userInitiated: true) }
        }
    }
}

/// Ícone na barra de menus (dá para tirar em Ajustes).
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let running = model.jobs.values.contains(where: \.isRunning)
        Image(systemName: running ? "camera.aperture" : "camera")
            .accessibilityLabel(running ? tr("\(AppInfo.displayName), trabalhando") : AppInfo.displayName)
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let running = model.shown.filter { model.jobs[$0.id]?.isRunning == true }
        if !running.isEmpty {
            Section("Em andamento") {
                ForEach(running) { session in
                    if let job = model.jobs[session.id] {
                        Button("\(session.eventName): \(job.title)", systemImage: "hourglass") {
                            model.selection = .session(session.id)
                            MainWindow.show()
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
                        MainWindow.show()
                        model.requestImport(card: card)
                    }
                }
            }
        }
        Section {
            Button("Abrir \(AppInfo.displayName)", systemImage: "macwindow") { MainWindow.show() }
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
}
