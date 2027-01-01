import AppKit
import IOKit.ps
import PhotoEditorCore
import PhotoEditorModel
import UserNotifications

/// O macOS de verdade, do jeito que o app usa (nos testes, é tudo de mentira).
@MainActor
final class Mac: MacServices {
    private var awake: NSObjectProtocol?

    func showWindow() { MainWindow.show() }
    func beep() { NSSound.beep() }
    var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func keepAwake(display: Bool, reason: String) {
        allowSleep()
        var options: ProcessInfo.ActivityOptions = [.userInitiated, .idleSystemSleepDisabled]
        if display { options.insert(.idleDisplaySleepDisabled) }
        awake = ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
    }

    func allowSleep() {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
    }

    // MARK: - Avisos

    func askToNotify() {
        guard !AppInfo.isDemo else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: - Cartões

    /// Só discos ligados neste Mac: perguntar a uma pasta de rede que caiu
    /// deixaria o app parado, esperando.
    func cards() -> [URL] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { volume in
            guard volume.path != "/", (try? volume.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal != false else { return false }
            return ImportScanner.looksLikeCameraCard(volume)
        }
    }

    func volumeName(_ volume: URL) -> String {
        (try? volume.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? volume.lastPathComponent
    }

    func eject(_ volume: URL) async throws {
        try await FileManager.default.unmountVolume(at: volume, options: [.allPartitionsAndEjectDisk, .withoutUI])
    }

    // MARK: - Lightroom

    func lightroom() -> LightroomState {
        guard let app = Lightroom.running else { return LightroomState() }
        return LightroomState(isRunning: true, launchedAt: app.launchDate)
    }

    func openLightroom(folder: URL, revealInFinder: Bool) {
        Lightroom.open(folder: folder, revealInFinder: revealInFinder)
    }

    func quitLightroom() async -> Bool { await Lightroom.quit() }

    // MARK: - Energia

    static var isOnAC: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) != "Battery Power"
    }
}

extension MacTools {
    /// O que o trabalho em segundo plano usa neste Mac.
    static var live: MacTools {
        let hangs = HangRecorder()
        return MacTools(
            analyzer: { thumbnails, measuresFocus, quick, measuresLight in
                PhotoAnalyzer(thumbnailsFolder: thumbnails, measureFocus: measuresFocus, quick: quick, measuresLight: measuresLight)
            },
            cameraModel: { PhotoAnalyzer.cameraModel(of: $0) },
            freeSpace: { Volume.freeSpace(at: $0) },
            isOnCard: { Volume.isCard(holding: $0) },
            isInCloud: { ICloud.contains($0) },
            onlyInCloud: { ICloud.cloudOnly(in: $0, files: $1) },
            download: { ICloud.download($0, files: $1) },
            setPinned: { ICloud.setPinned($0, $1) },
            captureHang: { hangs.record(in: $0) },
            archive: { try Archive.zip($0, to: $1) },
            readExport: { PhotoAnalyzer.readExport($0) },
            isOnlyInCloud: { ICloud.isDataless($0) },
            trash: { url in
                var place: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &place)
                return place as URL?
            }
        )
    }
}

/// O disco onde uma pasta está.
enum Volume {
    /// A pasta, ou a de cima, se ela ainda não existir.
    private static func existing(_ url: URL) -> URL {
        var folder = URL(fileURLWithPath: url.path).standardizedFileURL
        while !FileManager.default.fileExists(atPath: folder.path), folder.pathComponents.count > 1 {
            folder.deleteLastPathComponent()
        }
        return folder
    }

    static func freeSpace(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? existing(url).resourceValues(forKeys: keys) else { return nil }
        // Conta o que o macOS libera sozinho. Em discos externos vem zerado: vale o espaço livre comum.
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values.volumeAvailableCapacity.map(Int64.init)
    }

    /// Num cartão de câmera (pasta DCIM na raiz) ou noutro disco removível: o
    /// app nunca grava lá. O leitor do MacBook diz que o cartão é "interno".
    static func isCard(holding url: URL) -> Bool {
        guard let volume = (try? existing(url).resourceValues(forKeys: [.volumeURLKey]))?.volume,
              volume.path != "/", !volume.path.hasPrefix("/System/") else { return false }
        if (try? volume.resourceValues(forKeys: [.volumeIsRemovableKey]))?.volumeIsRemovable == true { return true }
        return ImportScanner.looksLikeCameraCard(volume)
    }
}

/// Quando uma foto trava, guarda o que o app estava fazendo, para dar para
/// achar a causa depois. Uma vez a cada dez minutos, sem esperar terminar.
private final class HangRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    private static let prefix = "Trava "

    func record(in folder: URL) {
        lock.lock()
        let isDue = Date().timeIntervalSince(last) > 600
        if isDue { last = Date() }
        lock.unlock()
        guard isDue else { return }

        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(Self.prefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in old.dropLast(4) { try? fileManager.removeItem(at: file) }

        let date = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "3", "-file", folder.appendingPathComponent(Self.prefix + date + ".txt").path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

/// Junta uma pasta num arquivo .zip, como o "Comprimir" do Finder.
enum Archive {
    static func zip(_ folder: URL, to file: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", folder.path, file.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// O que acontece no Mac e interessa ao app: cartões, Lightroom, energia e o
/// app vindo para a frente.
@MainActor
final class MacEvents {
    private let model: AppModel
    private var timer: Timer?

    init(_ model: AppModel) {
        self.model = model
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observe(workspace, name) { model, _ in model.refreshCards(announce: true) }
        }
        observe(workspace, NSWorkspace.didLaunchApplicationNotification) { model, app in
            if Lightroom.isLightroom(bundleIdentifier: app) { model.lightroomChanged(terminated: false) }
        }
        observe(workspace, NSWorkspace.didTerminateApplicationNotification) { model, app in
            if Lightroom.isLightroom(bundleIdentifier: app) { model.lightroomChanged(terminated: true) }
        }
        observe(.default, NSApplication.didBecomeActiveNotification) { model, _ in model.becameActive() }
        observe(.default, NSApplication.willTerminateNotification) { model, _ in
            model.flushPendingWrites()
            model.log.flush()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readPower() }
        }
    }

    func readPower() {
        model.power.update(onAC: Mac.isOnAC, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// Os avisos valem enquanto o app estiver aberto (não há quando parar).
    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (AppModel, _ app: String?) -> Void) {
        let model = model
        center.addObserver(forName: name, object: nil, queue: .main) { notification in
            let app = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { action(model, app) }
        }
    }
}
