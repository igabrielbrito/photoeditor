// As partes do app que falam com o macOS (câmera, vidro, placa de vídeo,
// atualização) não são conferidas no Linux: aqui ficam só os nomes que as
// telas usam delas. Ao mudar uma delas, mude aqui também.
import AppKit
import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

func nada<T>() -> T { fatalError() }

// Services/SystemServices.swift
enum Lightroom {
    static let bundleIdentifiers: [String] = []
    static var isInstalled: Bool { true }
    static var name: String { "" }
}
enum Finder {
    static func reveal(_ url: URL) {}
    static func reveal(_ urls: [URL]) {}
    static func open(_ url: URL) {}
    static func copyPath(_ url: URL) {}
    static func displayPath(_ url: URL) -> String { "" }
    @MainActor static func chooseFolder(title: String, message: String? = nil, prompt: String? = nil, startingAt: URL? = nil, allowFiles: Bool = false, allowMultiple: Bool = false, fileExtensions: [String] = []) -> [URL] { [] }
    @MainActor static func saveFile(title: String, message: String? = nil, name: String, type: UTType) -> URL? { nil }
}
enum LaunchAtLogin {
    static var isEnabled: Bool { false }
    static func set(_ enabled: Bool) throws {}
}

// Services/Mac.swift
@MainActor final class Mac: MacServices {
    func showWindow() {}
    func beep() {}
    var reducesMotion: Bool { false }
    func keepAwake(display: Bool, reason: String) {}
    func allowSleep() {}
    func askToNotify() {}
    func notify(title: String, body: String) {}
    func cards() -> [URL] { [] }
    func volumeName(_ volume: URL) -> String { "" }
    func eject(_ volume: URL) async throws {}
    func lightroom() -> LightroomState { LightroomState() }
    func openLightroom(folder: URL, revealInFinder: Bool) {}
    func quitLightroom() async -> Bool { true }
}
extension MacTools { static var live: MacTools { nada() } }
enum Volume {
    static func freeSpace(at url: URL) -> Int64? { nil }
    static func isCard(holding url: URL) -> Bool { false }
}
@MainActor final class MacEvents { init(_ model: AppModel) {}; func start() {}; func readPower() {} }

// Services/WindowWatch.swift, AppLocation.swift, ICloud.swift
@MainActor final class WindowWatch { init(_ model: AppModel) {}; func start() {} }
@MainActor enum AppLocation {
    static var isOtherCopyOpen: Bool { false }
    static func closeOlderCopies() {}
    static func checkAtLaunch(_ model: AppModel) {}
    static func register(_ app: URL) {}
    static func reopen(_ model: AppModel) {}
}
enum ICloud { static func contains(_ url: URL) -> Bool { false } }

// Services/PhotoAnalyzer.swift, EditRenderer.swift, Support/SampleImages.swift
struct PhotoAnalyzer {
    static let fullSize = 8192
    static let minimumFocusFaceWidth = 0.035
    var thumbnailsFolder: URL?
    var measureFocus = true
    var quick = false
    var measuresLight = true
    func analyze(_ url: URL, id: String) throws -> PhotoAnalysis { nada() }
    func measureLight(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? { nil }
    static func preview(of url: URL, maxSize: Int) -> CGImage? { nil }
    static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.82) {}
    static func scaled(_ image: CGImage, maxSize: Int) -> CGImage? { nil }
    static func readExport(_ url: URL) -> ExportReading? { nil }
    static func exportThumbnail(of url: URL, maxSize: Int) -> CGImage? { nil }
    static func writeExport(of picture: URL, to url: URL, width: Int, quality: Double, taken: String?, fraction: String = "", settings: String? = nil) -> Bool { false }
}
enum EditRenderer { @MainActor static func image(_ photo: NSImage, with edit: EditPreview) async -> NSImage? { nil } }
enum SampleImages {
    static func thumbnails(count: Int) -> [URL] { [] }
    static func drawing(_ name: String, hue: Double, brightness: Double, blur: Bool, variant: Int) -> URL { URL(fileURLWithPath: name) }
}
struct SeededGenerator: RandomNumberGenerator { init(seed: UInt64) {}; mutating func next() -> UInt64 { 0 } }

// Glow/
struct EDRGlow: View { var state: GlowState; var body: some View { EmptyView() } }
struct SwipeGlowState: Equatable { var progress: Double; var flashes: Int; var flashKeep: Bool; var hdr: Bool; var headroomFactor: Double; var frameRate: Int }
struct SwipeGlow: View { var state: SwipeGlowState; var body: some View { EmptyView() } }

// Services/Updater.swift
@Observable @MainActor final class Updater {
    static let shared = Updater()
    enum State: Equatable { case idle, checking, upToDate, available(AppRelease), downloading(AppRelease, Double), installing(AppRelease), failed(String) }
    enum UpdateError: Error { case server, refused, noFile, altered, unverified, invalidApp, translocated, readOnlyLocation, blocked, unzip; var offersDownloadsPage: Bool { false } }
    var state: State = .idle
    var isPresented = false
    private(set) var failure: UpdateError?
    private(set) var isRelaunching = false
    @ObservationIgnored var prepareForQuit: (() -> Void)?
    var downloadsPage: URL { nada() }
    var isBusy: Bool { false }
    func checkIfDue() {}
    func check(userInitiated: Bool) async {}
    func install(_ release: AppRelease, localFile: URL? = nil) async {}
    func installFromArgumentIfRequested() {}
    func showDemo() {}
    func openDownloadsPage() {}
    func openPermissionSettings() {}
    static func removeLeftovers() {}
}

// O que só existe no Darwin
typealias pid_t = Int32
func sysctlbyname(_ name: String, _ old: UnsafeMutableRawPointer?, _ size: UnsafeMutablePointer<Int>?, _ new: UnsafeMutableRawPointer?, _ length: Int) -> Int32 { 0 }
extension UserDefaults { func persistentDomain(forName name: String) -> [String: Any]? { nil } }
