import Foundation

/// De onde vêm as fotos de uma importação.
public struct ImportSource: Equatable, Sendable {
    /// A pasta DCIM do cartão, ou uma pasta qualquer.
    public var folder: URL
    public var extensions: Set<String>
    /// Copia para a pasta do evento. false = o evento é a própria pasta.
    public var copies: Bool
    /// Deixa de fora as fotos que já foram importadas antes.
    public var skipsImported: Bool
    /// Duas câmeras com o mesmo número de foto: acrescenta o modelo ao nome.
    public var tagsNamesWithCamera: Bool

    public init(folder: URL, extensions: Set<String>, copies: Bool, skipsImported: Bool = true, tagsNamesWithCamera: Bool = true) {
        self.folder = folder
        self.extensions = extensions
        self.copies = copies
        self.skipsImported = skipsImported
        self.tagsNamesWithCamera = tagsNamesWithCamera
    }
}

/// Traz as fotos para a pasta do evento: confere o espaço, copia uma a uma,
/// pula as que têm defeito e guarda o andamento enquanto copia. Nunca altera
/// nada na origem.
public struct PhotoIntake: Sendable {
    public struct Result: Equatable, Sendable {
        public var copied = 0
        /// Já estavam na pasta do evento.
        public var present = 0
        public var missing: [MissingFile] = []
        /// O cartão foi desconectado no meio.
        public var interruption: String?

        /// Tudo foi copiado e conferido: o cartão pode ser solto.
        public var isComplete: Bool { missing.isEmpty && interruption == nil }
        public var brought: Int { copied + present }
    }

    public var source: ImportSource
    public var ledger: ImportLedgerStore
    public var environment: JobEnvironment
    public var host: any JobHost

    public init(source: ImportSource, ledger: ImportLedgerStore, environment: JobEnvironment, host: any JobHost) {
        self.source = source
        self.ledger = ledger
        self.environment = environment
        self.host = host
    }

    public func run() async throws -> Result {
        await host.show(JobProgress(phase: .scanning))
        guard let session = await host.current() else { throw JobError.eventGone }
        var files = ImportScanner.scan(source.folder, extensions: source.extensions)
        guard source.copies else { return try await useFolder(files, session: session) }

        let folder = session.folderURL
        if source.skipsImported {
            let known = ledger.importedFingerprints(files)
            // Uma que já está na pasta e o evento não conhece (o app caiu no meio) entra nele.
            let listed = Set(session.photos.map { $0.id.lowercased() })
            files.removeAll { file in
                guard known.contains(file.fingerprint) else { return false }
                return listed.contains(file.fileName.lowercased()) || !FileManager.default.fileExists(atPath: folder.file(file.fileName).path)
            }
        }
        guard !files.isEmpty else {
            // Continuando uma cópia: não falta mais nada.
            if session.photos.isEmpty { throw JobError.noPhotos }
            return Result()
        }
        return try await copy(files, to: folder, session: session)
    }

    /// Trabalha na própria pasta: só anota as fotos que há nela.
    private func useFolder(_ files: [SourceFile], session: ImportSession) async throws -> Result {
        let names = ImportPlanner.withoutCompanions(files.map { ImportScanner.relativePath(of: $0.url, in: source.folder) })
        guard !names.isEmpty else { throw JobError.noPhotos }
        await host.change { $0.addPhotos(names) }
        await host.saveProgress()
        return Result(present: names.count)
    }

    private func copy(_ files: [SourceFile], to folder: URL, session: ImportSession) async throws -> Result {
        let fileManager = FileManager.default
        if case let .missing(bytes) = CopySpace.check(needed: files.reduce(0) { $0 + $1.size }, available: environment.freeSpace(folder)) {
            // Talvez parte das fotos já esteja lá: confere antes de desistir.
            let plan = plan(files, folder: folder)
            if case let .missing(left) = CopySpace.check(needed: plan.totalBytes, available: environment.freeSpace(folder)) {
                throw JobError.noSpace(missing: min(bytes, left))
            }
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        FileCopier.removeLeftovers(in: folder)
        let plan = plan(files, folder: folder)
        environment.log("cópia: \(plan.items.count) fotos, \(plan.totalBytes / 1_000_000) MB, \(plan.present.count) já na pasta")

        let started = Date()
        var result = Result(present: plan.present.count)
        var state = JobProgress(phase: .copying, total: plan.items.count, bytesTotal: plan.totalBytes, phaseStartedAt: started)
        await host.show(state)

        // O que já chegou e ainda não foi guardado no evento e no registro.
        var fresh = plan.present
        var saved = (files: 0, bytes: Int64(0), seconds: 0.0)
        func checkpoint() async {
            let items = fresh
            fresh = []
            let now = (files: result.copied, bytes: state.bytesDone, seconds: Date().timeIntervalSince(started))
            let step = (files: now.files - saved.files, bytes: now.bytes - saved.bytes, seconds: now.seconds - saved.seconds)
            saved = now
            let names = items.map(\.destination.lastPathComponent)
            await host.change { session in
                let known = session.photos.map(\.id)
                session.addPhotos(ImportPlanner.withoutCompanions(known + names))
                session.addTimings { timings in
                    timings.copySeconds += step.seconds
                    timings.copiedFiles += step.files
                    timings.copiedBytes += step.bytes
                }
                let arrived = Set(items.map(\.source.fileName))
                session.missingFiles?.removeAll { arrived.contains($0.name) }
                if session.missingFiles?.isEmpty == true { session.missingFiles = nil }
            }
            // O evento primeiro: se o app cair entre os dois, a foto é conferida
            // de novo. Ao contrário, ela seria pulada sem estar em evento nenhum.
            await host.saveProgress()
            ledger.record(items.map(\.source), eventName: session.eventName, folder: folder)
        }

        var run = CopyRun(plan.items)
        var hangs = HangWatch(limit: 2)
        while let item = run.next() {
            guard !Task.isCancelled else {
                await checkpoint()
                throw CancellationError()
            }
            let elapsed = Date().timeIntervalSince(started)
            await host.show(.copying(fileName: item.destination.lastPathComponent, bytesPerSecond: elapsed > 1 ? Double(state.bytesDone) / elapsed : nil))
            let copy = environment.copy
            // Um leitor de cartão pode parar de responder: nem 1 MB por segundo é demais.
            let limit = max(60, Double(item.source.size) / 1_000_000)
            let outcome = await HeavyWork.run(timeout: limit, quality: .userInitiated) { () -> Error? in
                do { try copy(item.source.url, item.destination); return nil } catch { return error }
            }
            var failure: CopyFailure?
            switch outcome {
            case .finished(nil):
                _ = hangs.record(timedOut: false)
                run.succeeded(item)
                result.copied += 1
                state.completed += 1
                state.bytesDone += item.source.size
                fresh.append(item)
            case let .finished(error?):
                _ = hangs.record(timedOut: false)
                failure = CopyFailure.classify(error, sourceIsThere: fileManager.fileExists(atPath: source.folder.path), destinationIsThere: fileManager.fileExists(atPath: folder.path))
                environment.log("cópia: falhou (\(String(describing: failure)))")
            case .timedOut:
                failure = hangs.record(timedOut: true) ? .stop(CopyFailure.sourceHanging) : .file(tr("o cartão demorou demais para responder"))
                environment.log("cópia: o leitor parou de responder")
            case .cancelled:
                await checkpoint()
                throw CancellationError()
            }
            if case let .file(reason)? = failure { run.failed(item, reason: reason) }
            if case let .stop(reason)? = failure {
                run.stop(at: item, reason: reason)
                result.interruption = reason
                break
            }
            await host.show(state)
            if fresh.count >= environment.checkpoint { await checkpoint() }
        }
        result.missing = run.missing
        await checkpoint()
        if !run.missing.isEmpty {
            let missing = run.missing
            await host.change { session in
                let names = Set(missing.map(\.name))
                session.missingFiles = (session.missingFiles ?? []).filter { !names.contains($0.name) } + missing
            }
            await host.saveProgress()
        }
        if let reason = result.interruption {
            // O cartão saiu: dá para analisar o que chegou. Com o disco cheio, não.
            let cardIsGone = reason == CopyFailure.sourceGone || reason == CopyFailure.sourceHanging
            if !cardIsGone || result.brought == 0 {
                throw JobError.copyStopped(reason: reason, copied: result.copied, missing: result.missing.count)
            }
        }
        return result
    }

    private func plan(_ files: [SourceFile], folder: URL) -> ImportPlan {
        ImportPlanner.plan(files: files, destinationFolder: folder, cameraTag: { file in
            guard source.tagsNamesWithCamera, let model = environment.cameraModel(file.url) else { return nil }
            return CameraNames.shortName(model)
        })
    }
}

/// O registro das fotos importadas, usado por mais de uma importação ao mesmo
/// tempo sem uma apagar o que a outra anotou.
public final class ImportLedgerStore: @unchecked Sendable {
    private let url: URL
    private let safety: DataSafety?
    private let lock = NSLock()
    private var loaded: ImportLedger?

    public init(url: URL, safety: DataSafety? = nil) {
        self.url = url
        self.safety = safety
    }

    private func ledger() -> ImportLedger {
        if let loaded { return loaded }
        let ledger = ImportLedger.load(from: url, safety: safety)
        loaded = ledger
        return ledger
    }

    /// O que deste cartão já foi importado, por evento (as fotos de uma pasta
    /// que não existe mais contam como novas).
    public func previouslyImported(_ files: [SourceFile]) -> [(entry: ImportLedger.Entry, files: [SourceFile])] {
        lock.lock(); defer { lock.unlock() }
        return ledger().previouslyImported(files) { FileManager.default.fileExists(atPath: $0) }
    }

    func importedFingerprints(_ files: [SourceFile]) -> Set<String> {
        Set(previouslyImported(files).flatMap { $0.files.map(\.fingerprint) })
    }

    @discardableResult
    public func record(_ files: [SourceFile], eventName: String, folder: URL) -> Bool {
        guard !files.isEmpty else { return true }
        lock.lock(); defer { lock.unlock() }
        var ledger = ledger()
        ledger.record(files, eventName: eventName, folder: folder)
        loaded = ledger
        return (try? ledger.save(to: url)) != nil
    }
}
