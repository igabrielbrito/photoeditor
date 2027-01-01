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
        /// Só estas podem ser trocadas (nil = todas).
        public var replaceable: Set<String>?
        /// Onde guardar o XMP dessas fotos antes de trocar (obrigatório para trocar).
        public var backupFolder: URL?

        public init(presetNames: [String: String] = [:], creatorTool: String, only: Set<String>? = nil, decided: Set<String> = [], replacingEdits: Bool = false, replaceable: Set<String>? = nil, backupFolder: URL? = nil) {
            self.presetNames = presetNames
            self.creatorTool = creatorTool
            self.only = only
            self.decided = decided
            self.replacingEdits = replacingEdits
            self.replaceable = replaceable
            self.backupFolder = backupFolder
        }

        func replacesEdits(of id: String) -> Bool { replacingEdits && replaceable?.contains(id) != false }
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
        /// As que ficaram para depois, porque alguém mandou parar (nil = foi até o fim).
        public var left: Set<String>?

        public init() {}

        /// Os números de uma gravação feita em duas partes.
        public func adding(_ more: Report) -> Report {
            var result = more
            result.written += written
            result.protected += protected
            result.replaced.formUnion(replaced)
            result.failed += failed
            result.firstError = firstError ?? more.firstError
            return result
        }
    }

    /// Grava (ou regrava) os XMP. Fotos que você editou no Lightroom ficam
    /// como estão; nas que você só classificou lá, a nota que você deu vira a
    /// decisão da foto aqui (menos nas que você acabou de decidir no app) e os
    /// ajustes ainda são atualizados.
    /// - Parameters:
    ///   - profile: o perfil que vale no evento (com as marcas dele).
    ///   - shouldStop: perguntado antes de cada foto (a edição mudou de novo: o resto fica para a próxima).
    @discardableResult
    public static func write(_ session: inout ImportSession, profile: Profile, options: Options, fileManager: FileManager = .default, shouldStop: () -> Bool = { false }, onProgress: (Int) -> Void = { _ in }) -> Report {
        var report = Report()
        var done = 0
        let duplicates = profile.editing.alternativeOutput == .duplicate, isConcluded = session.isConcluded
        for index in session.photos.indices {
            let photo = session.photos[index]
            if let only = options.only, !only.contains(photo.id) { continue }
            if report.left != nil || shouldStop() {
                report.left = (report.left ?? []).union([photo.id])
                continue
            }
            done += 1
            onProgress(done)
            // Uma foto que nunca foi editada não ganha XMP: no Lightroom, ela está como saiu da câmera.
            guard photo.analysis != nil, !session.isUntouched(photo) else { continue }
            writeOne(&session.photos[index], isConcluded: isConcluded, folder: session.folderURL, profile: profile, options: options, fileManager: fileManager, report: &report)
            if duplicates { writeAlternativeCopy(&session.photos[index], folder: session.folderURL, profile: profile, options: options, fileManager: fileManager) }
        }
        return report
    }

    /// - Parameter isConcluded: num evento concluído, a nota que você deu depois
    ///   no Lightroom fica no arquivo e espera você voltar a editar.
    private static func writeOne(_ photo: inout SessionPhoto, isConcluded: Bool, folder: URL, profile: Profile, options: Options, fileManager: FileManager, report: inout Report) {
        let image = folder.file(photo.id)
        let status = SidecarWriter.status(for: image, reference: photo.sidecarReference, fileManager: fileManager)
        // A foto foi apagada da pasta: não deixa um XMP sozinho no lugar dela.
        if status == .missing, !fileManager.fileExists(atPath: image.path) { return }

        var source = DecisionSource.app, waiting: WrittenSidecar?
        if options.decided.contains(photo.id) {
            source = .here(photo.verdict)
        } else if let written = photo.written, let file = status.file {
            // A nota (ou a bandeira) que você deu no Lightroom desde a última gravação.
            if let verdict = SidecarComposer.verdictChange(from: written, to: file, output: profile.output) {
                if isConcluded { waiting = written } else { photo.decideInLightroom(verdict) }
                source = .lightroom
            }
            // Foto editada lá: a nota de agora vira a referência (não volta a valer depois).
            if !status.isAppOwned, waiting == nil { photo.written?.sawInLightroom(file) }
        }

        guard status.isAppOwned || options.replacesEdits(of: photo.id) || options.decided.contains(photo.id) else {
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
                replacingEdits: options.replacesEdits(of: id) && options.backupFolder != nil,
                backup: { try backUp($0, of: id, to: options.backupFolder, fileManager: fileManager) },
                fileManager: fileManager
            )
            if var record = outcome.record {
                if let waiting { record.keepsMarksAsNew(since: waiting) }
                photo.recordWritten(record)
            }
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

    // MARK: - Gravação interrompida

    /// O app fechou no meio de uma gravação, antes de guardar o que gravou. Os
    /// XMP que já estão como ele queria são dele: sem isto, pareceriam edições
    /// suas (e as notas, decisões suas). Não altera nada.
    /// - Parameter edited: as que já eram edições suas (ver `PendingWork.edited`).
    /// - Returns: o registro que faltou guardar, foto a foto.
    public static func unrecorded(_ session: ImportSession, except edited: Set<String> = [], profile: Profile, options: Options) -> [String: WrittenSidecar] {
        var found: [String: WrittenSidecar] = [:]
        for photo in session.photos where photo.analysis != nil && !edited.contains(photo.id) && !session.isUntouched(photo) {
            let url = Sidecar.sidecarURL(for: session.folderURL.file(photo.id))
            guard let data = try? Data(contentsOf: url) else { continue }
            let hash = ContentHash.hex(ContentHash.fnv1a64(data)), before = photo.written
            guard hash != before?.hash ?? photo.writtenSidecarHash, let xml = String(data: data, encoding: .utf8), let file = try? Sidecar.parse(xml) else { continue }
            func sidecar(_ decision: CullDecision?, _ plan: EditPlan? = photo.plan) -> Sidecar {
                SidecarComposer.compose(decision: decision, plan: plan, output: profile.output, creatorTool: options.creatorTool, presetNames: options.presetNames)
            }
            // A versão da edição também pode ter sido trocada enquanto ele gravava.
            let versions = [photo.plan] + (photo.plan?.alternatives ?? []).map { alternative in
                var plan = photo.plan
                plan?.useAlternative(alternative.id)
                return plan
            }
            guard let develop = versions.lazy.map({ DevelopComparison.fingerprint(sidecar(nil, $0).settings) })
                .first(where: { DevelopComparison.change(file.settings, fingerprint: $0) == .none }) else { continue }

            let wanted = sidecar(photo.effectiveDecision)
            var record = WrittenSidecar(develop: develop, rating: file.rating, label: file.label, keywords: wanted.keywords, hash: hash, pick: file.pick, appMarks: file.marks)
            // As notas que o app deu: a de agora ou, se você decidiu (ou destacou) a foto enquanto ele gravava, a de antes.
            var own = [wanted.marks]
            if photo.override != nil || photo.highlight != nil {
                var before = photo
                before.highlight = nil
                own += [sidecar(photo.decision).marks, sidecar(before.effectiveDecision).marks]
            }
            if (file.pick ?? 0) != (before?.pick ?? 0) || !own.contains(file.marks) {
                if let before, SidecarComposer.verdictChange(from: before, to: file, output: profile.output) == nil {
                    // A nota continua a de antes.
                    record.appMarks = before.requested
                } else {
                    // Você deu esta nota no Lightroom: ela é nova, e vira a sua decisão na conferência.
                    let known = before?.fileMarks ?? wanted.marks
                    record.rating = known.rating
                    record.label = known.label
                    record.pick = before?.pick
                    record.appMarks = before?.requested ?? wanted.marks
                    record.hash = before?.hash ?? ""
                }
            }
            found[photo.id] = record
        }
        return found
    }

    // MARK: - Voltar atrás

    private static func backupURL(of id: String, in folder: URL) -> URL {
        Sidecar.sidecarURL(for: folder.file(id))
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
            let image = eventFolder.file(photo.id)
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
        let original = folder.file(photo.id)
        let copy = folder.file(name)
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
        // Sem registro, um XMP igual a este é do próprio app (ele fechou antes de guardar o que gravou).
        let reference = photo.alternativeSidecarHash.map { SidecarWriter.Reference(written: photo.alternativeWritten, legacyHash: $0, legacySettings: alternative.settings) }
            ?? SidecarWriter.Reference(legacyHash: "", legacySettings: sidecar.settings)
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
        /// O que o app sabia sobre o arquivo quando conferiu (se mudou, a conferência não vale mais).
        var known: WrittenSidecar?
        var knownHash: String?
        /// Quando o arquivo mudou.
        public var modifiedAt: Date?

        /// Edição sua que ainda não virou exemplo.
        /// - Parameter learnedAt: quando o app começou a ler o evento para aprender.
        public func isNewEdit(since learnedAt: Date?) -> Bool {
            guard status.isExample else { return false }
            guard let learnedAt, let modifiedAt else { return true }
            return modifiedAt > learnedAt
        }
    }

    /// Lê os XMP do evento e devolve só os que mudaram. Não altera nada.
    public static func check(_ session: ImportSession, fileManager: FileManager = .default) -> [String: Change] {
        var found: [String: Change] = [:]
        for photo in session.photos where photo.analysis != nil {
            let image = session.folderURL.file(photo.id)
            let reference = photo.sidecarReference
            let status = SidecarWriter.status(for: image, reference: reference, fileManager: fileManager)
            if status == .missing || status == .unchanged { continue }
            let modified = (try? fileManager.attributesOfItem(atPath: Sidecar.sidecarURL(for: image).path))?[.modificationDate] as? Date
            found[photo.id] = Change(status: status, known: photo.written, knownHash: photo.writtenSidecarHash, modifiedAt: modified)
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
            // O app mexeu no XMP desta foto depois da conferência: a leitura ficou velha.
            guard let change = found[photo.id], let file = change.status.file,
                  photo.written == change.known, photo.writtenSidecarHash == change.knownHash else { return }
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
