import Dispatch
import Foundation
import PhotoEditorTestSupport
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// O macOS de mentira: guarda o que o app pediu.
@MainActor
final class FakeMac: MacServices {
    var connected: [URL] = []
    var ejected: [URL] = []
    var notices: [(title: String, body: String)] = []
    var beeps = 0
    var asked = 0
    var isAwake = false
    var state = LightroomState()
    var opened: [(folder: URL, finder: Bool)] = []
    /// O Lightroom fecha quando o app pede?
    var quits = true
    var ejectError: Error?

    func showWindow() { windowsShown += 1 }
    var windowsShown = 0
    func beep() { beeps += 1 }
    var reducesMotion = false
    func keepAwake(display: Bool, reason: String) { isAwake = true }
    func allowSleep() { isAwake = false }
    func askToNotify() { asked += 1 }
    func notify(title: String, body: String) { notices.append((title, body)) }
    func cards() -> [URL] { connected }
    func volumeName(_ volume: URL) -> String { volume.lastPathComponent }

    func eject(_ volume: URL) async throws {
        if let ejectError { throw ejectError }
        ejected.append(volume)
        connected.removeAll { $0 == volume }
    }

    func lightroom() -> LightroomState { state }
    func openLightroom(folder: URL, revealInFinder: Bool) {
        opened.append((folder, revealInFinder))
        state = LightroomState(isRunning: true, launchedAt: state.launchedAt ?? Date())
    }

    func quitLightroom() async -> Bool {
        if quits { state = LightroomState() }
        return quits
    }
}

/// A análise sem a luz do RAW, de quem escolhe antes de editar.
struct DarkAnalyzer: PhotoAnalyzing {
    let analyzer: FakeAnalyzer
    var printRevision: Int { analyzer.printRevision }

    func analyze(_ url: URL, id: String) throws -> PhotoAnalysis {
        var analysis = try analyzer.analyze(url, id: id)
        analysis.meteringVersion = nil
        return analysis
    }

    func refineFocus(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? { analyzer.refineFocus(url, analysis: analysis) }
    func featurePrint(of image: URL) -> [Float]? { analyzer.featurePrint(of: image) }

    func measureLight(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? {
        analyzer.noteLight(analysis.id)
        var lit = analysis
        lit.meteringVersion = 2
        return lit
    }
}

/// Analisa de mentira. O nome da foto decide as medidas: um momento por
/// minuto, com 5 fotos da mesma cena, e a última de cada um tremida.
final class FakeAnalyzer: PhotoAnalyzing, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []
    private var gate: (@Sendable (Int) -> Void)?
    private var brokenPhotos: Set<String> = []
    private var revision = FeaturePrint.revision

    var analyzed: [String] { lock.withLock { seen } }
    private var lit: [String] = []
    /// As que tiveram a luz medida depois, na hora de editar.
    var measured: [String] { lock.withLock { lit } }
    func noteLight(_ id: String) { lock.withLock { lit.append(id) } }
    /// A conta de impressão digital que este Mac de mentira faz.
    var printRevision: Int { get { lock.withLock { revision } } set { lock.withLock { revision = newValue } } }
    /// Chamado antes de cada foto, com quantas já foram.
    func onEach(_ action: (@Sendable (Int) -> Void)?) { lock.withLock { gate = action } }
    func fail(_ ids: Set<String>) { lock.withLock { brokenPhotos = ids } }

    struct Unreadable: LocalizedError { var errorDescription: String? { "arquivo com defeito" } }

    static func number(_ id: String) -> Int { Int(id.prefix { $0 != "." }.filter(\.isNumber).suffix(4)) ?? 0 }
    static func isBlurry(_ id: String) -> Bool { number(id) % 5 == 0 }

    func analyze(_ url: URL, id: String) throws -> PhotoAnalysis {
        let (count, action, isBroken) = lock.withLock { () -> (Int, (@Sendable (Int) -> Void)?, Bool) in
            seen.append(id)
            return (seen.count, gate, brokenPhotos.contains(id))
        }
        action?(count)
        guard !isBroken, FileManager.default.fileExists(atPath: url.path) else { throw Unreadable() }
        var analysis = Self.analysis(id)
        analysis.featurePrint = Self.print(id, revision: printRevision)
        analysis.printRevision = printRevision
        return analysis
    }

    /// Cada conta dá números diferentes para a mesma foto.
    static func print(_ id: String, revision: Int) -> [Float] {
        let number = Double(number(id))
        return (0..<16).map { Float($0) * Float(number) * 0.004 + Float(revision - FeaturePrint.revision) }
    }

    func featurePrint(of image: URL) -> [Float]? { Self.print(image.deletingPathExtension().lastPathComponent, revision: printRevision) }

    static func analysis(_ id: String) -> PhotoAnalysis {
        let number = Double(number(id))
        var analysis = PhotoAnalysis(
            id: id,
            captureDate: Date(timeIntervalSinceReferenceDate: 820_000_000 + ((number - 1) / 5).rounded(.down) * 60 + (number - 1).truncatingRemainder(dividingBy: 5) * 4),
            cameraModel: "Canon EOS 5D Mark III",
            iso: 1600,
            asShotTemperature: 4800,
            asShotTint: 6,
            sharpness: isBlurry(id) ? 6 : 400 + number.truncatingRemainder(dividingBy: 7),
            exposure: ExposureStats(meanLuma: 0.3 + number.truncatingRemainder(dividingBy: 10) / 100, highlightClip: 0.01, shadowClip: 0.05),
            faces: [],
            // Fotos seguidas se parecem.
            featurePrint: (0..<16).map { Float($0) * Float(number) * 0.004 }
        )
        analysis.tone = ToneStats(p5: 0.05, p50: 0.3, p95: 0.8, localContrast: 0.1, haze: 0.1, brightLights: 0, coloredLights: 0)
        analysis.meteringVersion = 2
        analysis.printRevision = FeaturePrint.revision
        if id.hasPrefix(secondCamera) {
            // Outra pessoa, com o relógio 90 segundos adiantado.
            analysis.cameraModel = "Canon EOS 6D"
            analysis.cameraSerial = "0123456"
            analysis.captureDate?.addTimeInterval(90)
        }
        return analysis
    }

    /// As fotos com este começo no nome são de outra câmera (veja `Stage.shoot`).
    static let secondCamera = "SIX"

    func refineFocus(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? { analysis }
}

/// O que o trabalho em segundo plano recebe do Mac.
final class FakeLab: @unchecked Sendable {
    let analyzer = FakeAnalyzer()
    private let lock = NSLock()
    private var space: Int64?
    private var cards: [String] = []
    private var cloud: Set<String> = []
    private var pins: [Bool] = []
    private var beforeWriting: (@Sendable () -> Void)?
    private var afterReading: (@Sendable () -> Void)?
    private var beforeReading: (@Sendable () -> Void)?
    private let sidecarQueue = DispatchSpecificKey<Bool>()

    init() { Disk.sidecars.setSpecific(key: sidecarQueue, value: true) }

    /// Chamado quando o app vai começar a gravar (ou reler) os XMP de um evento, na fila deles.
    func onWriting(_ action: (@Sendable () -> Void)?) { lock.withLock { beforeWriting = action } }
    /// Chamado quando o app vai ler os XMP de uma pasta que está no iCloud.
    func onReading(_ action: (@Sendable () -> Void)?) { lock.withLock { beforeReading = action } }
    /// Chamado quando o app acabou de ler os XMP para conferir o Lightroom.
    func onChecked(_ action: (@Sendable () -> Void)?) { lock.withLock { afterReading = action } }

    var freeSpace: Int64? { get { lock.withLock { space } } set { lock.withLock { space = newValue } } }
    var cardPaths: [String] { get { lock.withLock { cards } } set { lock.withLock { cards = newValue } } }
    /// Fotos que estão só na nuvem (nil = a pasta não está no iCloud).
    var onlyInCloud: Set<String> { get { lock.withLock { cloud } } set { lock.withLock { cloud = newValue } } }
    var pinned: [Bool] { lock.withLock { pins } }
    var isInCloud = false

    // MARK: - Exportações

    private var exportsSeen: [String] = []
    /// Todas as fotos exportadas que o app leu, na ordem.
    var exportsRead: [String] { lock.withLock { exportsSeen } }
    /// O Lixo de mentira (nil = o macOS não deixa).
    var trashFolder: URL?

    /// Uma foto de mentira é um texto: "cena hora fração luz".
    private func readExport(_ url: URL) -> ExportReading? {
        lock.withLock { exportsSeen.append(url.lastPathComponent) }
        guard let parts = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: " "), parts.count >= 4, let scene = Double(parts[0]), let light = Double(parts[3]) else { return nil }
        let pixels = (0..<PhotoLook.side * PhotoLook.side * 3).map { UInt8(min(255, (120 + 90 * sin(Double($0) / 40 * scene)) * light)) }
        return ExportReading(width: 3000, height: 2000, taken: "2026:12:20 \(parts[1])", fraction: String(parts[2]), camera: "Canon EOS 6D", look: PhotoLook(pixels: pixels))
    }

    private func trash(_ url: URL) throws -> URL? {
        guard let trashFolder else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let place = trashFolder.appendingPathComponent(UUID().uuidString + " " + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: place)
        return place
    }

    var tools: MacTools {
        MacTools(
            analyzer: { _, _, _, measuresLight in
                if measuresLight { return self.analyzer }
                return DarkAnalyzer(analyzer: self.analyzer)
            },
            cameraModel: { _ in "Canon EOS 5D Mark III" },
            freeSpace: { _ in self.freeSpace },
            isOnCard: { url in
                let isWriting = DispatchQueue.getSpecific(key: self.sidecarQueue) == true
                self.lock.withLock { isWriting ? self.beforeWriting : self.afterReading }?()
                return self.cardPaths.contains { url.path.hasPrefix($0) }
            },
            isInCloud: { _ in self.isInCloud },
            onlyInCloud: { _, files in
                self.lock.withLock { self.beforeReading }?()
                return files.filter(self.onlyInCloud.contains)
            },
            download: { _, files in self.onlyInCloud = self.onlyInCloud.subtracting(files) },
            setPinned: { _, pinned in self.lock.withLock { self.pins.append(pinned) } },
            archive: { folder, file in try FileManager.default.copyItem(at: folder, to: file) },
            readExport: { self.readExport($0) },
            isOnlyInCloud: { self.onlyInCloud.contains($0.lastPathComponent) },
            trash: { try self.trash($0) }
        )
    }
}

/// Um Mac de mentira com cartão, disco e o app aberto.
@MainActor
final class Stage {
    let root: URL
    let mac = FakeMac()
    let lab = FakeLab()
    let defaults: UserDefaults
    private(set) var model: AppModel
    var volume: URL { root.appendingPathComponent("Volumes/CARTAO") }
    var card: URL { volume.appendingPathComponent("DCIM") }
    var pictures: URL { root.appendingPathComponent("Fotos") }
    private(set) var support: URL

    init(_ name: String = #function) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pe-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "pe-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.set(root.appendingPathComponent("Fotos").path, forKey: "destinationRootPath")
        support = root.appendingPathComponent("Dados")
        model = Self.make(support: support, mac: mac, lab: lab, defaults: defaults)
        lab.cardPaths = [volume.path]
    }

    private static func make(support: URL, mac: FakeMac, lab: FakeLab, defaults: UserDefaults) -> AppModel {
        AppModel(place: AppPlace(support: support, caches: support.deletingLastPathComponent().appendingPathComponent("Cache"), version: "0.11.0", build: "1"), mac: mac, tools: lab.tools, preferences: Preferences(defaults: defaults))
    }

    func close() { try? FileManager.default.removeItem(at: root) }

    /// Abre o app (de novo, se já estava aberto) com os mesmos dados.
    @discardableResult
    func open() async -> AppModel {
        model = Self.make(support: support, mac: mac, lab: lab, defaults: defaults)
        model.start()
        await model.waitForStart()
        return model
    }

    /// O app fecha agora, sem esperar o que estava no meio, e abre de novo com o
    /// que já tinha chegado ao disco.
    @discardableResult
    func closeNow() async throws -> AppModel {
        model.flushPendingWrites()
        // Uma cópia do disco num instante só: se uma gravação de fundo mudou algo
        // enquanto ela era feita, tira outra.
        var next = root.appendingPathComponent("Dados-\(UUID().uuidString)")
        while true {
            let before = files(in: support)
            let isWhole = (try? FileManager.default.copyItem(at: support, to: next)) != nil
            if isWhole, files(in: support) == before { break }
            next = root.appendingPathComponent("Dados-\(UUID().uuidString)")
        }
        support = next
        // O app de antes morreu: ele não continua copiando para a mesma pasta.
        let old = model, busy = old.sessions.map(\.id).filter(old.isBusy)
        busy.forEach(old.pause)
        try? await wait { !busy.contains(where: old.isBusy) }
        return await open()
    }

    private func files(in folder: URL) -> [String: [Int64]] {
        var result: [String: [Int64]] = [:]
        for case let name as String in FileManager.default.enumerator(atPath: folder.path) ?? .init() {
            let values = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
            result[name] = [(values?[.size] as? NSNumber)?.int64Value ?? 0, Int64(((values?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1_000_000), (values?[.systemFileNumber] as? NSNumber)?.int64Value ?? 0]
        }
        return result
    }

    /// O app cai no meio da gravação que `action` começa: só os primeiros XMP
    /// ficam prontos, e do resto fica o que estava no disco. Depois, abre de novo.
    /// - Parameter change: muda o evento no disco antes de o app abrir de novo.
    @discardableResult
    func crash(writing id: UUID, keeping done: Int, changing change: (inout ImportSession) -> Void = { _ in }, _ action: () async throws -> Void) async throws -> AppModel {
        let support = support, aside = root.appendingPathComponent("Queda-\(UUID().uuidString)")
        lab.onWriting {
            // Só a primeira gravação.
            if !FileManager.default.fileExists(atPath: aside.path) { try? FileManager.default.copyItem(at: support, to: aside) }
        }
        let old = sidecars(of: id)
        try await action()
        try await idle(id)
        lab.onWriting(nil)
        let new = sidecars(of: id)
        for name in new.keys.filter({ new[$0] != old[$0] }).sorted().dropFirst(done) {
            let url = folder(id).appendingPathComponent(name)
            if let text = old[name] { try text.write(to: url, atomically: true, encoding: .utf8) } else { try FileManager.default.removeItem(at: url) }
        }
        model.flushPendingWrites()
        try FileManager.default.moveItem(at: support, to: root.appendingPathComponent("Antes-\(UUID().uuidString)"))
        try FileManager.default.moveItem(at: aside, to: support)
        let store = SessionStore(root: model.sessionStore.root, safety: DataSafety(root: support))
        if var event = store.load(id) {
            change(&event)
            try store.save(event)
        }
        return await open()
    }

    /// Os XMP da pasta do evento.
    func sidecars(of id: UUID) -> [String: String] {
        guard let folder = model.session(id)?.folderURL, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        return Dictionary(uniqueKeysWithValues: names.filter { $0.hasSuffix(".xmp") }.compactMap { name in
            (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)).map { (name, $0) }
        })
    }

    /// O que está nos XMP, sem a hora em que o app gravou cada um.
    func contents(of id: UUID) -> [String: String] {
        sidecars(of: id).mapValues { $0.replacingOccurrences(of: #"xmp:MetadataDate="[^"]*""#, with: "", options: .regularExpression) }
    }

    /// Os valores de um ajuste em todos os XMP do evento.
    func values(_ key: String, of id: UUID) -> Set<String?> {
        Set(sidecars(of: id).values.map { try? Sidecar.parse($0).settings.values[key] })
    }

    // MARK: - Fotos

    /// Fotografa: põe arquivos novos no cartão.
    @discardableResult
    func shoot(_ count: Int, from first: Int = 1, folder: String = "100CANON", camera: String = "IMG") throws -> [String] {
        let names = try (first..<(first + count)).map { index -> String in
            let name = camera + String(format: "_%04ld.CR2", index)
            let url = card.appendingPathComponent("\(folder)/\(name)")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("\(folder)/\(name) \(String(repeating: "x", count: index % 40))".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_790_000_000 + Double(index) * 7)], ofItemAtPath: url.path)
            return name
        }
        if !mac.connected.contains(volume) { mac.connected.append(volume) }
        return names
    }

    func cardFiles() -> [String] {
        (FileManager.default.enumerator(at: volume, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }.map(\.lastPathComponent).sorted()
    }

    func order(_ name: String = "Culto", appendTo: UUID? = nil, ejects: Bool = false, _ change: (inout EventOptions) -> Void = { _ in }) -> ImportOrder {
        let profile = model.currentProfile!
        var options = EventOptions(profile: profile)
        change(&options)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        return ImportOrder(source: card, volume: volume, ejects: ejects, appendTo: appendTo, eventName: name, eventDate: date, folder: model.destination(eventName: name, date: date).folder, profileID: profile.id, options: options)
    }

    /// Importa e espera terminar.
    func importEvent(_ name: String = "Culto", _ change: (inout EventOptions) -> Void = { _ in }) async throws -> UUID {
        let id = try XCTUnwrap(model.startImport(order(name, change)))
        try await idle(id)
        return id
    }

    /// Dois presets no primeiro perfil: um colorido (o padrão) e um P&B.
    func addPresets() throws {
        let model = model, id = model.profiles[0].id, folder = root.appendingPathComponent("Presets")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func preset(_ name: String, _ attributes: String) -> String {
            """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:PresetType="Normal" crs:UUID="\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))" crs:ProcessVersion="15.4" \(attributes) crs:HasSettings="True">
            <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">\(name)</rdf:li></rdf:Alt></crs:Name></rdf:Description></rdf:RDF></x:xmpmeta>
            """
        }
        try preset("Palco", "crs:Contrast2012=\"+40\" crs:Vibrance=\"+20\" crs:Exposure2012=\"+0.30\"").write(to: folder.appendingPathComponent("Palco.xmp"), atomically: true, encoding: .utf8)
        try preset("PB", "crs:Contrast2012=\"+60\" crs:ConvertToGrayscale=\"True\"").write(to: folder.appendingPathComponent("PB.xmp"), atomically: true, encoding: .utf8)
        _ = try model.profileStore.importPresets(from: [folder], into: id)
        let presets = model.profileStore.loadPresets(for: id)
        model.presets[id] = presets
        var profile = model.profiles[0]
        profile.editing.defaultPresetID = presets.first { $0.name == "Palco" }?.id
        model.save(profile)
    }

    // MARK: - Esperar

    struct TooLong: Error {}

    func wait(_ seconds: Double = 15, _ condition: () -> Bool) async throws {
        let limit = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < limit else { throw TooLong() }
            try await Task.sleep(for: .milliseconds(4))
        }
    }

    /// Espera a cópia, a análise, os cálculos e os XMP do evento.
    func idle(_ id: UUID) async throws {
        try await wait { !self.model.isBusy(id) && self.model.calculations[id] == nil }
        if model.session(id) != nil { await model.settleSidecars(id) }
        try await wait { !self.model.hasSidecarWork(id) || self.model.session(id)?.status != .ready }
    }

    // MARK: - Uma coisa no meio de outra, sempre na mesma hora

    /// O app confere o Lightroom e, depois de ler os XMP, espera por `action`.
    func checkLightroom(_ id: UUID, afterReading action: () async throws -> Void) async throws {
        let read = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        lab.onChecked {
            read.signal()
            goOn.wait()
        }
        let check = Task { await model.checkLightroom(id) }
        try await wait { read.wait(timeout: .now()) == .success }
        lab.onChecked(nil)
        try await action()
        goOn.signal()
        await check.value
    }

    /// Aperta ⌘Z e, com ele começado e esperando o disco, faz outra coisa.
    /// - Returns: o que foi desfeito.
    func undo(_ id: UUID, during action: () -> Void) async throws -> UndoneStep? {
        Disk.other.suspend()
        let undo = Task { await model.undoNow() }
        do {
            defer { Disk.other.resume() }
            try await wait { self.model.sidecarHolds[id] != nil }
            action()
        }
        return await undo.value
    }

    /// Segura uma fila do app até a função devolvida ser chamada.
    func hold(_ queues: WorkQueues, _ id: UUID) -> () -> Void {
        let gate = AsyncStream<Void>.makeStream()
        queues.add(id) { for await _ in gate.stream { break } }
        return { gate.continuation.yield() }
    }

    /// Espera o app guardar e aprender o que você ensinou.
    func settleLessons() async throws {
        func isIdle() -> Bool { [model.reviewSaves, model.reviewLessons, model.knowledgeLoads].allSatisfy(\.busy.isEmpty) }
        repeat {
            try await wait { isIdle() }
            // Quem saiu de uma fila ainda pode entrar em outra.
            try await Task.sleep(for: .milliseconds(5))
        } while !isIdle()
    }

    // MARK: - Olhar o disco

    func folder(_ id: UUID) -> URL { model.session(id)!.folderURL }
    func sidecar(_ photo: String, of id: UUID) -> URL { Sidecar.sidecarURL(for: folder(id).appendingPathComponent(photo)) }
    func text(_ photo: String, of id: UUID) throws -> String { try String(contentsOf: sidecar(photo, of: id), encoding: .utf8) }
    func rating(_ photo: String, of id: UUID) throws -> Int? { try Sidecar.parse(text(photo, of: id)).rating }
    func photo(_ name: String, of id: UUID) -> SessionPhoto? { model.session(id)?.photos.first { $0.id == name } }

    /// Você edita (ou só dá uma nota) no Lightroom.
    func editInLightroom(_ photo: String, of id: UUID, _ values: [String: String] = [:], rating: Int?) throws {
        var settings = try Sidecar.parse(text(photo, of: id)).settings
        for (key, value) in values { settings.values[key] = value }
        try LightroomFile(settings, rating: rating).xml().write(to: sidecar(photo, of: id), atomically: true, encoding: .utf8)
    }
}
