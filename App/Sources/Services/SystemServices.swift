import AppKit
import Foundation
import PhotoEditorCore
import ServiceManagement
import UniformTypeIdentifiers

/// Integração com o Lightroom instalado no Mac.
enum Lightroom {
    /// Lightroom (desktop) e Lightroom Classic.
    static let bundleIdentifiers = ["com.adobe.lightroomCC", "com.adobe.LightroomClassicCC7"]

    static var applicationURL: URL? {
        for identifier in bundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) { return url }
        }
        return nil
    }

    static var isInstalled: Bool { applicationURL != nil }

    static var name: String {
        applicationURL.map { FileManager.default.displayName(atPath: $0.path) } ?? "Lightroom"
    }

    /// Abre o Lightroom e mostra a pasta no Finder, pronta para arrastar.
    static func open(folder: URL, revealInFinder: Bool = true) {
        if let url = applicationURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
        if revealInFinder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    /// O Lightroom aberto agora, se estiver.
    static var running: NSRunningApplication? {
        for identifier in bundleIdentifiers {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first(where: { !$0.isTerminated }) {
                return app
            }
        }
        return nil
    }

    static func isLightroom(bundleIdentifier: String?) -> Bool {
        bundleIdentifier.map(bundleIdentifiers.contains) ?? false
    }

    /// Pede para o Lightroom fechar (como o ⌘Q) e espera até ~30 s.
    /// Devolve false se ele não fechou (uma janela pedindo confirmação, ou o
    /// macOS não deixou o app pedir).
    @MainActor
    static func quit() async -> Bool {
        guard let app = running else { return true }
        guard app.terminate() else { return false }
        for _ in 0..<120 {
            if app.isTerminated { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return app.isTerminated
    }
}

enum Finder {
    static func reveal(_ url: URL) { reveal([url]) }

    static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    /// "Imagens › PhotoEditor": o caminho a partir da sua pasta, com os nomes
    /// que o Finder mostra.
    static func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var names: [String] = [], current = url.standardizedFileURL
        while current.path != home, current.path != "/Volumes", current.pathComponents.count > 1 {
            names.insert(FileManager.default.displayName(atPath: current.path), at: 0)
            current.deleteLastPathComponent()
        }
        return names.joined(separator: " › ")
    }

    @MainActor
    static func chooseFolder(title: String, message: String? = nil, prompt: String = tr("Escolher"), startingAt: URL? = nil, allowFiles: Bool = false, allowMultiple: Bool = false, fileExtensions: [String] = []) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message ?? ""
        panel.prompt = prompt
        panel.canChooseDirectories = true
        panel.canChooseFiles = allowFiles
        panel.allowsMultipleSelection = allowMultiple
        panel.canCreateDirectories = true
        if !fileExtensions.isEmpty {
            panel.allowedContentTypes = fileExtensions.compactMap { UTType(filenameExtension: $0) }
        }
        if let startingAt { panel.directoryURL = startingAt }
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Pergunta onde salvar um arquivo (nil = desistiu).
    @MainActor
    static func saveFile(title: String, message: String? = nil, name: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.message = message ?? ""
        panel.prompt = tr("Salvar")
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
