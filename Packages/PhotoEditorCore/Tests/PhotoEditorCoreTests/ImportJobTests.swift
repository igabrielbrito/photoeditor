import Foundation
import XCTest
@testable import PhotoEditorCore

/// Analisa de mentira: devolve medidas inventadas, e pode errar ou travar.
final class FakeAnalyzer: PhotoAnalyzing, @unchecked Sendable {
    var broken: Set<String> = []
    var hanging: Set<String> = []
    var hangSeconds = 0.6
    /// Chamado depois de cada foto analisada.
    var afterEach: (@Sendable (Int) -> Void)?
    private let lock = NSLock()
    private var seen: [String] = []
    private var refined: [String] = []

    struct Unreadable: LocalizedError { var errorDescription: String? { "arquivo com defeito" } }

    var analyzed: [String] { lock.lock(); defer { lock.unlock() }; return seen }
    var refinedPhotos: [String] { lock.lock(); defer { lock.unlock() }; return refined }

    func analyze(_ url: URL, id: String) throws -> PhotoAnalysis {
        if hanging.contains(id) { Thread.sleep(forTimeInterval: hangSeconds) }
        if broken.contains(id) { throw Unreadable() }
        guard FileManager.default.fileExists(atPath: url.path) else { throw Unreadable() }
        lock.lock()
        seen.append(id)
        let count = seen.count
        lock.unlock()
        afterEach?(count)
        let number = Double(id.filter(\.isNumber).suffix(4)) ?? 0
        return Fixtures.photo(id, date: Date(timeIntervalSinceReferenceDate: 820_000_000 + number * 30), print: (0..<16).map { Float($0) * Float(number) * 0.3 })
    }

    func refineFocus(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? {
        lock.lock(); defer { lock.unlock() }
        refined.append(analysis.id)
        return analysis
    }
}

/// O dono do evento, como o app: junta os pedaços e salva no disco.
actor FakeHost: JobHost {
    var session: ImportSession?
    let store: SessionStore
    let output: OutputSettings
    var progress: [JobProgress] = []
    var summary: DecisionSummary?
    var saves = 0
    /// O que você faz no app enquanto o trabalho roda.
    var meanwhile: (@Sendable (inout ImportSession) -> Void)?

    init(_ session: ImportSession, store: SessionStore, output: OutputSettings = OutputSettings()) {
        self.session = session
        self.store = store
        self.output = output
    }

    func current() -> ImportSession? { session }
    func remove() { session = nil }
    func act(_ change: @escaping @Sendable (inout ImportSession) -> Void) { meanwhile = change }

    func change(_ change: @escaping @Sendable (inout ImportSession) -> Void) {
        guard var current = session else { return }
        change(&current)
        if let action = meanwhile, current.summary.analyzed > 0 {
            action(&current)
            meanwhile = nil
        }
        session = current
    }

    func saveProgress() {
        guard let session else { return }
        try? store.save(session)
        saves += 1
    }

    func show(_ progress: JobProgress) { self.progress.append(progress) }
    func show(_ event: PipelineEvent) { if case let .decided(summary) = event { self.summary = summary } }

    func editsStaying(with decided: [SessionPhoto]) -> Set<String> {
        guard let session else { return [] }
        return session.edited(among: session.changingSides(with: decided), known: [])
    }

    func writeSidecars(onProgress: @escaping @Sendable (Int) -> Void) -> SidecarBatch.Report {
        guard var after = session else { return SidecarBatch.Report() }
        let before = after.photos
        let report = SidecarBatch.write(&after, profile: Profile(name: "Teste", output: output), options: .init(creatorTool: "Teste"), onProgress: onProgress)
        _ = session?.merge(written: after.photos, startedFrom: before)
        return report
    }
}

/// Uma importação inteira, do cartão ao XMP, com o que pode dar errado no caminho.
final class ImportJobTests: XCTestCase {
    private var root: URL!
    private var card: URL { root.appendingPathComponent("CARTAO/DCIM") }
    private var events: URL { root.appendingPathComponent("Fotos") }
    private var ledger: ImportLedgerStore!
    private var store: SessionStore!

    override func setUpWithError() throws {
        root = try Fixtures.temporaryDirectory()
        ledger = ImportLedgerStore(url: root.appendingPathComponent("import-ledger.json"))
        store = SessionStore(root: root.appendingPathComponent("Sessions"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: - Apoio

    @discardableResult
    private func shoot(_ count: Int, from first: Int = 1, folder: String = "100CANON", ext: String = "CR2") throws -> [String] {
        try (first..<(first + count)).map { index in
            let name = String(format: "IMG_%04ld.%@", index, ext)
            let url = card.appendingPathComponent("\(folder)/\(name)")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("\(folder)/\(name) \(String(repeating: "x", count: index % 40))".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_790_000_000 + Double(index) * 7)], ofItemAtPath: url.path)
            return name
        }
    }

    private func event(_ name: String = "Culto") -> ImportSession {
        ImportSession(eventName: name, folderPath: events.appendingPathComponent("2026-12-20 \(name)").path, profileID: UUID(), eventDate: Date(timeIntervalSince1970: 1_790_000_000))
    }

    private func intake(_ host: FakeHost, copies: Bool = true, folder: URL? = nil, environment: JobEnvironment = JobEnvironment()) -> PhotoIntake {
        PhotoIntake(source: ImportSource(folder: folder ?? card, extensions: ImportSettings().extensions, copies: copies), ledger: ledger, environment: environment, host: host)
    }

    private func analysis(_ host: FakeHost, analyzer: FakeAnalyzer = FakeAnalyzer(), environment: JobEnvironment = JobEnvironment(), concurrency: Int = 4) -> EventAnalysis {
        EventAnalysis(profile: Profile(name: "Teste"), knowledge: ProfileKnowledge(), analyzer: analyzer, thumbnails: root.appendingPathComponent("Thumbs"), concurrency: concurrency, priority: .userInitiated, environment: environment, host: host)
    }

    private func contents(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    private func cardSnapshot() throws -> [String: String] {
        var result: [String: String] = [:]
        for case let url as URL in FileManager.default.enumerator(at: card, includingPropertiesForKeys: nil)! where !url.hasDirectoryPath {
            let date = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
            result[url.lastPathComponent] = "\(try FileCopier.hashFile(url)) \(date.timeIntervalSince1970)"
        }
        return result
    }

    // MARK: - Do cartão ao XMP

    func testAWholeImport() async throws {
        let names = try shoot(120)
        let before = try cardSnapshot()
        let host = FakeHost(event(), store: store)
        let copied = try await intake(host).run()
        XCTAssertEqual(copied, .init(copied: 120))
        XCTAssertTrue(copied.isComplete)
        // O cartão já pode sair: nada mais depende dele.
        try FileManager.default.moveItem(at: card, to: root.appendingPathComponent("fora"))

        let analyzer = FakeAnalyzer()
        let report = try await analysis(host, analyzer: analyzer).run()
        XCTAssertEqual(report.written, 120)
        XCTAssertEqual(analyzer.analyzed.count, 120)

        let done = await host.session!
        XCTAssertEqual(done.status, .ready)
        XCTAssertEqual(done.photos.map(\.id), names)
        XCTAssertEqual(done.summary.analyzed, 120)
        XCTAssertEqual(done.summary.waiting, 0)
        XCTAssertEqual(done.timings?.copiedFiles, 120)
        XCTAssertEqual(done.timings?.analyzedPhotos, 120)
        XCTAssertEqual(contents(done.folderPath).filter { $0.hasSuffix(".xmp") }.count, 120)
        XCTAssertTrue(contents(done.folderPath).allSatisfy { !$0.hasSuffix(".partial") })
        // O que está no disco é o que está na tela.
        XCTAssertEqual(store.load(done.id)?.photos, done.photos)

        // O cartão ficou como estava.
        try FileManager.default.moveItem(at: root.appendingPathComponent("fora"), to: card)
        XCTAssertEqual(try cardSnapshot(), before)

        // A barra nunca volta para trás depois que a análise começa.
        let bar = await host.progress.drop { $0.phase == .scanning || $0.phase == .copying }.map(\.barFraction)
        XCTAssertEqual(bar, bar.sorted())
    }

    func testTheCardShowsOnlyWhatIsMissing() async throws {
        try shoot(10)
        let host = FakeHost(event(), store: store)
        _ = try await intake(host).run()
        try shoot(5, from: 11)
        // O mesmo cartão, mais tarde: só as novas.
        let again = try await intake(host).run()
        XCTAssertEqual(again, .init(copied: 5))
        let photos = await host.session!.photos.count
        XCTAssertEqual(photos, 15)
        // Nada novo: não é erro num evento que já tem fotos.
        let nothing = try await intake(host).run()
        XCTAssertEqual(nothing, .init())
        // Num evento novo, é.
        let fresh = FakeHost(event("Outro"), store: store)
        do {
            _ = try await intake(fresh).run()
            XCTFail("devia avisar que não há fotos novas")
        } catch { XCTAssertEqual(error as? JobError, .noPhotos) }
    }

    func testTheJPEGNextToARAWIsCopiedButIsNotAnotherPhoto() async throws {
        try shoot(3)
        try shoot(3, ext: "JPG")
        try shoot(1, from: 9, ext: "JPG")
        let host = FakeHost(event(), store: store)
        var job = intake(host)
        job.source.extensions = ImportSettings(fileTypes: .rawAndJPEG).extensions
        let result = try await job.run()
        XCTAssertEqual(result.copied, 7)
        let session = await host.session!
        XCTAssertEqual(Set(session.photos.map(\.id)), ["IMG_0001.CR2", "IMG_0002.CR2", "IMG_0003.CR2", "IMG_0009.JPG"])
        XCTAssertEqual(contents(session.folderPath).count, 7)
    }

    func testAFolderUsedAsItIsKeepsSubfolders() async throws {
        try shoot(2, folder: "Manha")
        try shoot(2, folder: "Noite")
        var session = event()
        session.folderPath = card.path
        let host = FakeHost(session, store: store)
        let result = try await intake(host, copies: false).run()
        XCTAssertEqual(result.present, 4)
        let photos = await host.session!.photos.map(\.id)
        XCTAssertEqual(Set(photos), ["Manha/IMG_0001.CR2", "Manha/IMG_0002.CR2", "Noite/IMG_0001.CR2", "Noite/IMG_0002.CR2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: events.path))
    }

    // MARK: - O que dá errado na cópia

    func testABadFileDoesNotStopTheOthers() async throws {
        try shoot(30)
        let tries = Counter()
        var environment = JobEnvironment(checkpoint: 10)
        environment.copy = { source, destination in
            if source.lastPathComponent == "IMG_0007.CR2" {
                tries.add()
                throw CocoaError(.fileReadCorruptFile)
            }
            try FileCopier.copyVerified(from: source, to: destination)
        }
        let host = FakeHost(event(), store: store)
        let result = try await intake(host, environment: environment).run()
        XCTAssertEqual(result.copied, 29)
        XCTAssertFalse(result.isComplete, "o cartão não pode ser solto")
        XCTAssertEqual(tries.value, 2, "tenta de novo no fim")
        let session = await host.session!
        XCTAssertEqual(session.missingFiles?.map(\.name), ["IMG_0007.CR2"])
        XCTAssertEqual(session.photos.count, 29)
        let saves = await host.saves
        XCTAssertGreaterThanOrEqual(saves, 3, "guarda o andamento durante a cópia")

        // Mais tarde, com o arquivo bom: vem só ele, e o aviso some.
        let later = try await intake(host).run()
        XCTAssertEqual(later.copied, 1)
        let fixed = await host.session!
        XCTAssertNil(fixed.missingFiles)
        XCTAssertEqual(fixed.photos.count, 30)
    }

    func testNoSpaceIsCheckedBeforeCopying() async throws {
        try shoot(5)
        let host = FakeHost(event(), store: store)
        let environment = JobEnvironment(freeSpace: { _ in 900_000_000 })
        do {
            _ = try await intake(host, environment: environment).run()
            XCTFail("não cabia")
        } catch let JobError.noSpace(missing) {
            XCTAssertGreaterThan(missing, 100_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: events.path), "nada foi criado")
        let photos = await host.session!.photos
        XCTAssertTrue(photos.isEmpty)
    }

    func testAFullDiskStopsAndKeepsWhatWasCopied() async throws {
        try shoot(20)
        let copies = Counter()
        let environment = JobEnvironment(copy: { source, destination in
            if copies.add() > 12 { throw CocoaError(.fileWriteOutOfSpace) }
            try FileCopier.copyVerified(from: source, to: destination)
        }, checkpoint: 5)
        let host = FakeHost(event(), store: store)
        do {
            _ = try await intake(host, environment: environment).run()
            XCTFail("o disco encheu")
        } catch let JobError.copyStopped(reason, copied, missing) {
            XCTAssertEqual(reason, CopyFailure.diskFull)
            XCTAssertEqual(copied, 12)
            XCTAssertEqual(missing, 8)
        }
        let session = await host.session!
        XCTAssertEqual(session.photos.count, 12)
        XCTAssertEqual(session.missingFiles?.count, 8)
        // Liberou espaço: copia só as que faltam.
        let rest = try await intake(host).run()
        XCTAssertEqual(rest.copied, 8)
        let final = await host.session!
        XCTAssertEqual(final.photos.count, 20)
        XCTAssertNil(final.missingFiles)
    }

    func testPullingTheCardKeepsWhatWasCopied() async throws {
        try shoot(20)
        let copies = Counter(), card = card, away = root.appendingPathComponent("longe")
        let environment = JobEnvironment(copy: { source, destination in
            if copies.add() == 9 { try FileManager.default.moveItem(at: card, to: away) }
            try FileCopier.copyVerified(from: source, to: destination)
        })
        let host = FakeHost(event(), store: store)
        let result = try await intake(host, environment: environment).run()
        XCTAssertEqual(result.copied, 8)
        XCTAssertEqual(result.missing.count, 12)
        XCTAssertEqual(result.interruption, CopyFailure.sourceGone)
        // O que chegou é analisado normalmente.
        _ = try await analysis(host).run()
        let session = await host.session!
        XCTAssertEqual(session.summary.analyzed, 8)
        XCTAssertEqual(session.missingFiles?.count, 12)
        // O cartão voltou.
        try FileManager.default.moveItem(at: away, to: card)
        let rest = try await intake(host).run()
        XCTAssertEqual(rest.copied, 12)
        let final = await host.session!
        XCTAssertNil(final.missingFiles)
        XCTAssertEqual(final.photos.count, 20)
    }

    func testAnInterruptedCopyLeavesNoHalfFiles() async throws {
        try shoot(3)
        let session = event()
        try FileManager.default.createDirectory(at: session.folderURL, withIntermediateDirectories: true)
        try Data("metade".utf8).write(to: session.folderURL.appendingPathComponent(".IMG_0001.CR2.ABCD1234.partial"))
        let host = FakeHost(session, store: store)
        _ = try await intake(host).run()
        XCTAssertEqual(contents(session.folderPath), ["IMG_0001.CR2", "IMG_0002.CR2", "IMG_0003.CR2"])
    }

    func testPausingTheCopyAndGoingOn() async throws {
        try shoot(40)
        let host = FakeHost(event(), store: store)
        let gate = Counter()
        let environment = JobEnvironment(copy: { source, destination in
            gate.add()
            try FileCopier.copyVerified(from: source, to: destination)
            Thread.sleep(forTimeInterval: 0.01)
        })
        let job = intake(host, environment: environment)
        let task = Task { try await job.run() }
        while gate.value < 10 { try await Task.sleep(nanoseconds: 2_000_000) }
        task.cancel()
        let outcome = await task.result
        XCTAssertThrowsError(try outcome.get()) { XCTAssertTrue($0 is CancellationError) }
        let partial = await host.session!.photos.count
        XCTAssertGreaterThanOrEqual(partial, 8)
        XCTAssertLessThan(partial, 40)
        // A cópia que estava no meio termina sozinha e não atrapalha.
        try await Task.sleep(nanoseconds: 50_000_000)
        _ = try await intake(host).run()
        let final = await host.session!
        XCTAssertEqual(Set(final.photos.map(\.id)).count, 40)
        XCTAssertEqual(contents(final.folderPath).count, 40)
    }

    func testTwoCardsAtTheSameTimeBothStayInTheLedger() async throws {
        try shoot(60, folder: "A")
        try shoot(60, from: 101, folder: "B")
        let first = FakeHost(event("Um"), store: store), second = FakeHost(event("Dois"), store: store)
        let environment = JobEnvironment(checkpoint: 7)
        let a = intake(first, folder: card.appendingPathComponent("A"), environment: environment)
        let b = intake(second, folder: card.appendingPathComponent("B"), environment: environment)
        async let one = a.run()
        async let two = b.run()
        _ = try await (one, two)
        let files = ImportScanner.scan(card, extensions: ImportSettings().extensions)
        let reopened = ImportLedgerStore(url: root.appendingPathComponent("import-ledger.json"))
        XCTAssertEqual(reopened.previouslyImported(files).map(\.files.count), [60, 60])
    }

    // MARK: - Análise

    private func imported(_ count: Int) async throws -> FakeHost {
        try shoot(count)
        let host = FakeHost(event(), store: store)
        _ = try await intake(host).run()
        return host
    }

    func testPausingAndGoingOnAnalyzesOnlyWhatIsMissing() async throws {
        let host = try await imported(100)
        let analyzer = FakeAnalyzer()
        let count = Counter()
        analyzer.afterEach = { _ in count.add(); Thread.sleep(forTimeInterval: 0.004) }
        let job = analysis(host, analyzer: analyzer, environment: JobEnvironment(checkpoint: 10))
        let task = Task { try await job.run() }
        while count.value < 45 { try await Task.sleep(nanoseconds: 2_000_000) }
        let pausedAt = Date()
        task.cancel()
        _ = await task.result
        XCTAssertLessThan(Date().timeIntervalSince(pausedAt), 0.5, "pausar é na hora")
        let paused = await host.session!
        XCTAssertGreaterThanOrEqual(paused.summary.analyzed, 40)
        XCTAssertLessThan(paused.summary.analyzed, 100)
        // O app fechou e abriu: vale o que está no disco.
        let reopened = SessionStore(root: root.appendingPathComponent("Sessions"))
        let saved = reopened.load(paused.id)!
        XCTAssertEqual(saved.summary.analyzed, paused.summary.analyzed)

        let next = FakeHost(saved, store: reopened), rest = FakeAnalyzer()
        _ = try await analysis(next, analyzer: rest).run()
        XCTAssertEqual(rest.analyzed.count, 100 - saved.summary.analyzed)
        let done = await next.session!
        XCTAssertEqual(done.status, .ready)
        XCTAssertEqual(done.summary.analyzed, 100)
        XCTAssertEqual(done.timings?.analyzedPhotos, 100)
    }

    func testABrokenPhotoIsReportedAndTheOthersGoOn() async throws {
        let host = try await imported(12)
        let analyzer = FakeAnalyzer()
        analyzer.broken = ["IMG_0003.CR2", "IMG_0008.CR2"]
        _ = try await analysis(host, analyzer: analyzer).run()
        let session = await host.session!
        XCTAssertEqual(session.status, .ready)
        XCTAssertEqual(session.summary.failed, 2)
        XCTAssertEqual(session.summary.waiting, 0)
        let summary = await host.summary
        XCTAssertEqual(summary?.failures, ["arquivo com defeito": 2])
        XCTAssertEqual(contents(session.folderPath).filter { $0.hasSuffix(".xmp") }.count, 10)
    }

    func testOnePhotoThatHangsDoesNotStopTheEvent() async throws {
        let host = try await imported(20)
        let analyzer = FakeAnalyzer()
        analyzer.hanging = ["IMG_0005.CR2"]
        let captures = Counter()
        let environment = JobEnvironment(captureHang: { captures.add() }, photoTimeout: 0.15)
        _ = try await analysis(host, analyzer: analyzer, environment: environment, concurrency: 2).run()
        let session = await host.session!
        XCTAssertEqual(session.status, .ready)
        XCTAssertEqual(session.photos.filter { $0.analysis == nil }.map { "\($0.id) \($0.error ?? "-")" }, ["IMG_0005.CR2 \(EventAnalysis.tooSlow)"])
        XCTAssertEqual(captures.value, 1)
    }

    func testManyHangsInARowStopAndKeepThePhotosInTheQueue() async throws {
        let host = try await imported(30)
        let analyzer = FakeAnalyzer()
        // Da 11 em diante, o macOS parou de responder.
        analyzer.hanging = Set((11...30).map { String(format: "IMG_%04d.CR2", $0) })
        let environment = JobEnvironment(photoTimeout: 0.1, checkpoint: 4)
        do {
            _ = try await analysis(host, analyzer: analyzer, environment: environment, concurrency: 2).run()
            XCTFail("devia parar")
        } catch { XCTAssertEqual(error as? JobError, .hanging) }
        let session = await host.session!
        XCTAssertEqual(session.summary.analyzed, 10)
        XCTAssertEqual(session.summary.failed, 0, "a culpa não é das fotos")
        XCTAssertEqual(session.summary.waiting, 20)
        // Reiniciou o Mac: continua.
        _ = try await analysis(host).run()
        let done = await host.session!
        XCTAssertEqual(done.summary.analyzed, 30)
    }

    func testAReviewDuringTheAnalysisIsKept() async throws {
        let host = try await imported(60)
        await host.act { session in
            let ids = Set(session.photos.filter { $0.analysis != nil }.prefix(3).map(\.id))
            session.editPhotos(ids) { $0.override = .reject }
        }
        _ = try await analysis(host, environment: JobEnvironment(checkpoint: 10)).run()
        let session = await host.session!
        let mine = session.photos.filter { $0.override == .reject }
        XCTAssertEqual(mine.count, 3)
        XCTAssertEqual(session.summary.reviewed, 3)
        for photo in mine { XCTAssertEqual(photo.written?.rating, -1, "a sua escolha foi para o XMP") }
    }

    func testPhotosThatArriveDuringTheAnalysisAreAnalyzedToo() async throws {
        let host = try await imported(20)
        try shoot(10, from: 101)
        await host.act { session in session.addPhotos((101...110).map { String(format: "IMG_%04d.CR2", $0) }) }
        for name in (101...110).map({ String(format: "IMG_%04d.CR2", $0) }) {
            let folder = await host.session!.folderURL
            try FileManager.default.copyItem(at: card.appendingPathComponent("100CANON/\(name)"), to: folder.appendingPathComponent(name))
        }
        _ = try await analysis(host, environment: JobEnvironment(checkpoint: 5)).run()
        let session = await host.session!
        XCTAssertEqual(session.summary.analyzed, 30)
        XCTAssertEqual(session.summary.waiting, 0)
    }

    func testRemovingTheEventStopsTheWork() async throws {
        let host = try await imported(20)
        await host.remove()
        do {
            _ = try await analysis(host).run()
            XCTFail("o evento saiu da lista")
        } catch { XCTAssertEqual(error as? JobError, .eventGone) }
    }

    func testAnEventWithoutSelectionOrEditingStaysThatWay() async throws {
        let host = try await imported(6)
        await host.change { session in
            session.cullingEnabled = false
            session.editingEnabled = false
        }
        _ = try await analysis(host).run()
        // Refazer depois (perfil novo, "aprender com as correções") não liga de volta.
        var session = await host.session!
        XCTAssertEqual(session.summary.rejected, 0)
        var profile = Profile(name: "Exigente")
        profile.culling.focusLevel = .strict
        EventProcessor.decide(&session, profile: profile, knowledge: ProfileKnowledge())
        XCTAssertEqual(session.summary.rejected, 0)
        XCTAssertTrue(session.photos.allSatisfy { $0.plan?.source == EditPlan.Source.none })
    }

    func testBurstsGetASecondLook() async throws {
        try shoot(4)
        let host = FakeHost(event(), store: store)
        _ = try await intake(host).run()
        final class Bursts: PhotoAnalyzing, @unchecked Sendable {
            let fake = FakeAnalyzer()
            func analyze(_ url: URL, id: String) throws -> PhotoAnalysis {
                var analysis = try fake.analyze(url, id: id)
                analysis.captureDate = Date(timeIntervalSinceReferenceDate: 820_000_000)
                analysis.featurePrint = Array(repeating: 0.5, count: 16)
                var face = FaceInfo(bounds: NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.3))
                face.leftEyeBounds = NormalizedRect(x: 0.45, y: 0.4, width: 0.03, height: 0.02)
                analysis.faces = [face]
                return analysis
            }
            func refineFocus(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? { fake.refineFocus(url, analysis: analysis) }
        }
        let analyzer = Bursts()
        var job = analysis(host)
        job.analyzer = analyzer
        _ = try await job.run()
        XCTAssertEqual(Set(analyzer.fake.refinedPhotos).count, 4)
        let phases = await host.progress.map(\.phase)
        XCTAssertTrue(phases.contains(.refining))
    }
}

/// Conta de várias threads.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }

    @discardableResult
    func add() -> Int {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return count
    }
}
