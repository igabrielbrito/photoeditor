import AppKit
import Foundation
import PhotoEditorCore
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications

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

    /// Abre o Lightroom, copia o caminho da pasta (para colar na aba Local) e
    /// mostra a pasta no Finder, pronta para arrastar.
    static func open(folder: URL, revealInFinder: Bool = true) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folder.path, forType: .string)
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
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func chooseFolder(title: String, message: String? = nil, prompt: String = "Escolher", startingAt: URL? = nil, allowFiles: Bool = false, allowMultiple: Bool = false, fileExtensions: [String] = []) -> [URL] {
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
}

enum Notifications {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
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

/// Um cartão de câmera conectado.
struct CameraCard: Identifiable, Equatable {
    var volume: URL
    var name: String
    var photoCount: Int?
    var totalBytes: Int64?
    var newestDate: Date?
    var oldestDate: Date?
    /// Fotos que já foram importadas antes (cartão não formatado).
    var previouslyImported: [(eventName: String, count: Int)] = []

    var id: String { volume.path }
    var dcim: URL { volume.appendingPathComponent("DCIM", isDirectory: true) }
    var isScanned: Bool { photoCount != nil }
    var previouslyImportedCount: Int { previouslyImported.reduce(0) { $0 + $1.count } }

    static func == (lhs: CameraCard, rhs: CameraCard) -> Bool {
        lhs.volume == rhs.volume && lhs.photoCount == rhs.photoCount && lhs.totalBytes == rhs.totalBytes
            && lhs.previouslyImportedCount == rhs.previouslyImportedCount
    }
}

/// Avisa quando um cartão com pasta DCIM é conectado ou removido.
@MainActor
final class VolumeMonitor {
    var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            })
        }
    }

    static func connectedCards() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { volume in
            guard volume.path != "/" else { return false }
            return ImportScanner.looksLikeCameraCard(volume)
        }
    }

    static func eject(_ volume: URL) throws {
        try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
    }
}
