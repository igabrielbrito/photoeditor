import Foundation

/// Grava os XMP de um evento.
public enum SidecarBatch {
    public struct Options: Sendable {
        public var presetNames: [String: String]
        /// Quem gravou ("PhotoEditor 0.11.0").
        public var creatorTool: String
        /// nil = todas as fotos do evento.
        public var only: Set<String>?
        /// Fotos que você acabou de decidir aqui: a sua escolha vale mais que
        /// a nota que está no Lightroom.
        public var decided: Set<String>
        /// Você mandou atualizar também as fotos que editou no Lightroom.
        public var replacingEdits: Bool
        /// Onde guardar o XMP dessas fotos antes de trocar (obrigatório para trocar).
        public var backupFolder: URL?

        public init(presetNames: [String: String] = [:], creatorTool: String, only: Set<String>? = nil, decided: Set<String> = [], replacingEdits: Bool = false, backupFolder: URL? = nil) {
            self.presetNames = presetNames
            self.creatorTool = creatorTool
            self.only = only
            self.decided = decided
            self.replacingEdits = replacingEdits
            self.backupFolder = backupFolder
        }
    }

    public struct Report: Sendable, Equatable {
        /// XMP gravados de verdade (os que não mudaram não são regravados).
        public var written = 0
        /// Fotos com edições suas no Lightroom, em que o app não mexeu na edição.
        public var protected = 0
        /// Fotos com edições suas que você mandou atualizar (o XMP antigo ficou guardado).
        public var replaced: Set<String> = []
        /// Não deu para gravar, e o primeiro motivo.
        public var failed = 0
        public var firstError: String?

        public init() {}
    }

    /// Grava (ou regrava) os XMP. Fotos que você editou no Lightroom ficam
    /// como estão; nas que você só classificou lá, a nota que você deu vira a
    /// decisão da foto aqui (menos nas que você acabou de decidir no app) e os
    /// ajustes ainda são atualizados.
    /// - Parameter profile: o perfil que vale no evento (com as marcas dele).
    @discardableResult
    public static func write(_ session: inout ImportSession, profile: Profile, options: Options, fileManager: FileManager = .default, onProgress: (Int) -> Void = { _ in }) -> Report {
        var report = Report()
        var done = 0
        let duplicates = profile.editing.alternativeOutput == .duplicate
        for index in session.photos.indices {
            let photo = session.photos[index]
            if let only = options.only, !only.contains(photo.id) { continue }
            done += 1
            onProgress(done)
            guard photo.analysis != nil else { continue }
            writeOne(&session.photos[index], folder: session.folderURL, profile: profile, options: options, fileManager: fileManager, report: &report)
            if duplicates { writeAlternativeCopy(&session.photos[index], folder: session.folderURL, profile: profile, options: options, fileManager: fileManager) }
        }
        return report
    }

    private static func writeOne(_ photo: inout SessionPhoto, folder: URL, profile: Profile, options: Options, fileManager: FileManager, report: inout Report) {
        let image = folder.appendingPathComponent(photo.id)
        let status = SidecarWriter.status(for: image, reference: photo.sidecarReference, fileManager: fileManager)
        // A foto foi apagada da pasta: não deixa um XMP sozinho no lugar dela.
        if status == .missing, !fileManager.fileExists(atPath: image.path) { return }

        var source = DecisionSource.app
        if options.decided.contains(photo.id) {
            source = .here(photo.verdict)
        } else if let written = photo.written, let file = status.file {
            // A nota (ou a bandeira) que você deu no Lightroom desde a última gravação.
            if let verdict = SidecarComposer.verdictChange(from: written, to: file, output: profile.output) {
                photo.decideInLightroom(verdict)
                source = .lightroom
            }
            // Foto editada lá: a nota de agora vira a referência (não volta a valer depois).
            if !status.isAppOwned { photo.written?.sawInLightroom(file) }
        }

        guard status.isAppOwned || options.replacingEdits || options.decided.contains(photo.id) else {
            report.protected += 1
            return
        }
        let sidecar = SidecarComposer.compose(decision: photo.effectiveDecision, plan: photo.plan, output: profile.output, creatorTool: options.creatorTool, presetNames: options.presetNames)
        let id = photo.id
        do {
            let outcome = try SidecarWriter.write(
                sidecar,
                for: image,
                reference: photo.sidecarReference,
                knownStatus: status,
                decision: source,
                replacingEdits: options.replacingEdits && options.backupFolder != nil,
                backup: { try backUp($0, of: id, to: options.backupFolder, fileManager: fileManager) },
                fileManager: fileManager
            )
            if let record = outcome.record { photo.recordWritten(record) }
            if outcome.changedFile { report.written += 1 }
            switch outcome {
            case .written where !status.isAppOwned: report.replaced.insert(id)
            case .marked, .keptExisting: report.protected += 1
            case .current where !status.isAppOwned: report.protected += 1
            default: break
            }
        } catch {
            report.failed += 1
            if report.firstError == nil { report.firstError = error.localizedDescription }
        }
    }

    // MARK: - Voltar atrás

    private static func backupURL(of id: String, in folder: URL) -> URL {
        Sidecar.sidecarURL(for: folder.appendingPathComponent(id))
    }

    private static func backUp(_ data: Data, of id: String, to folder: URL?, fileManager: FileManager) throws {
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        let url = backupURL(of: id, in: folder)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Traz de volta os XMP que você tinha editado no Lightroom, como estavam
    /// antes da troca. Se você editou a foto de novo depois da troca, a edição
    /// nova fica. Devolve os que voltaram.
    /// - Parameter photos: as fotos como estão agora no evento (com o que o app gravou por último).
    @discardableResult
    public static func restoreEdits(of photos: [SessionPhoto], in eventFolder: URL, from backupFolder: URL, fileManager: FileManager = .default) -> Set<String> {
        var restored = Set<String>()
        for photo in photos {
            let image = eventFolder.appendingPathComponent(photo.id)
            guard let data = try? Data(contentsOf: backupURL(of: photo.id, in: backupFolder)),
                  fileManager.fileExists(atPath: image.path),
                  SidecarWriter.status(for: image, reference: photo.sidecarReference, fileManager: fileManager).isAppOwned,
                  (try? data.write(to: Sidecar.sidecarURL(for: image), options: .atomic)) != nil else { continue }
            restored.insert(photo.id)
        }
        return restored
    }

    // MARK: - Cópia com a outra versão

    static let alternativeKeyword = "\(SidecarComposer.keywordPrefix): versão alternativa"

    /// Cria (uma vez) a cópia do RAW com a versão alternativa e grava o XMP dela.
    /// A cópia fica na pasta do evento, nunca no cartão. No disco do Mac a
    /// cópia é um clone: só ocupa espaço de verdade se um dos arquivos mudar.
    private static func writeAlternativeCopy(_ photo: inout SessionPhoto, folder: URL, profile: Profile, options: Options, fileManager: FileManager) {
        guard photo.verdict == .keep, let plan = photo.plan, let alternative = AlternativeFiles.candidate(in: plan) else { return }
        let name = photo.alternativeFile ?? AlternativeFiles.fileName(for: photo.id, tag: AlternativeFiles.tag(for: alternative))
        let original = folder.appendingPathComponent(photo.id)
        let copy = folder.appendingPathComponent(name)
        if !fileManager.fileExists(atPath: copy.path) {
            guard (try? fileManager.copyItem(at: original, to: copy)) != nil else { return }
        }
        photo.alternativeFile = name

        var version = plan
        version.settings = alternative.settings
        version.presetID = alternative.presetID
        version.alternatives = nil
        version.needsReview = nil
        var decision = photo.effectiveDecision
        decision?.isHighlight = false
        var sidecar = SidecarComposer.compose(decision: decision, plan: version, output: profile.output, creatorTool: options.creatorTool, presetNames: options.presetNames)
        if profile.output.writeKeywords { sidecar.keywords.append(alternativeKeyword) }
        let reference = SidecarWriter.Reference(written: photo.alternativeWritten, legacyHash: photo.alternativeSidecarHash, legacySettings: alternative.settings)
        if let record = (try? SidecarWriter.write(sidecar, for: copy, reference: reference, fileManager: fileManager))?.record {
            photo.alternativeWritten = record
            photo.alternativeSidecarHash = record.hash
        }
    }

    /// O que o app sabe sobre o XMP da cópia com a versão alternativa.
    public static func alternativeReference(_ photo: SessionPhoto) -> SidecarWriter.Reference? {
        guard photo.alternativeFile != nil else { return nil }
        let settings = photo.plan.flatMap { AlternativeFiles.candidate(in: $0)?.settings }
        return SidecarWriter.Reference(written: photo.alternativeWritten, legacyHash: photo.alternativeSidecarHash, legacySettings: settings)
    }

    // MARK: - Conferir o Lightroom

    /// O XMP de uma foto que mudou desde a última gravação do app.
    public struct Change: Sendable {
        public var status: SidecarStatus
        /// O que o app tinha gravado quando conferiu (se gravar de novo, a conferência não vale mais).
        var knownHash: String?
        /// Edição sua que ainda não virou exemplo.
        public var isNewEdit: Bool
        /// Quando o arquivo mudou.
        public var modifiedAt: Date?
    }

    /// Lê os XMP do evento e devolve só os que mudaram. Não altera nada.
    public static func check(_ session: ImportSession, fileManager: FileManager = .default) -> [String: Change] {
        var found: [String: Change] = [:]
        for photo in session.photos where photo.analysis != nil {
            let image = session.folderURL.appendingPathComponent(photo.id)
            let reference = photo.sidecarReference
            let status = SidecarWriter.status(for: image, reference: reference, fileManager: fileManager)
            if status == .missing || status == .unchanged { continue }
            let modified = (try? fileManager.attributesOfItem(atPath: Sidecar.sidecarURL(for: image).path))?[.modificationDate] as? Date
            var isNewEdit = false
            if case .edited = status {
                // Editada antes do último aprendizado: já virou exemplo.
                let learned = session.learnedAt.flatMap { since in modified.map { $0 <= since } } ?? false
                isNewEdit = status.isExample && !learned
            }
            found[photo.id] = Change(status: status, knownHash: reference.written?.hash ?? reference.legacyHash, isNewEdit: isNewEdit, modifiedAt: modified)
        }
        return found
    }
}

public extension ImportSession {
    /// Traz para o evento o que mudou no Lightroom: a nota (ou a bandeira) que
    /// você deu lá vira a decisão da foto. Devolve as decisões que vieram de lá.
    @discardableResult
    mutating func merge(lightroom found: [String: SidecarBatch.Change], output: OutputSettings) -> [(photoID: String, verdict: Verdict)] {
        var decisions: [(photoID: String, verdict: Verdict)] = []
        editPhotos(Set(found.keys)) { photo in
            // O app gravou esta foto depois da conferência: a leitura ficou velha.
            guard let change = found[photo.id], let file = change.status.file,
                  (photo.written?.hash ?? photo.writtenSidecarHash) == change.knownHash else { return }
            var decided = false
            if let written = photo.written, let verdict = SidecarComposer.verdictChange(from: written, to: file, output: output) {
                decided = true
                if photo.decideInLightroom(verdict) { decisions.append((photo.id, verdict)) }
            }
            // O que foi conferido vira a referência (a mesma mudança não volta a valer).
            if case let .appSettings(_, hash) = change.status {
                if let adopted = photo.sidecarReference.adopting(file, hash: hash) { photo.recordWritten(adopted) }
            } else {
                photo.written?.sawInLightroom(file)
            }
            // A sua nota já responde ao que o app pediria agora: ele não a troca pela dele.
            if decided {
                let wanted = photo.wantedMarks(output)
                photo.written?.appMarks = wanted
            }
        }
        return decisions
    }
}

extension SessionPhoto {
    /// Você classificou a foto no Lightroom: vale como decidida por você, mesmo
    /// quando concorda com o app (uma foto com 4 estrelas suas não vira
    /// rejeitada depois). Devolve se mudou algo.
    @discardableResult
    mutating func decideInLightroom(_ verdict: Verdict) -> Bool {
        guard override != verdict || reviewedInBulk != nil else { return false }
        override = verdict
        reviewedInBulk = nil
        return true
    }

    /// A nota e o rótulo que o app daria à foto agora.
    func wantedMarks(_ output: OutputSettings) -> WrittenSidecar.Marks {
        SidecarComposer.compose(decision: effectiveDecision, plan: nil, output: output, creatorTool: "").marks
    }
}
