import Foundation

/// Tudo o que muda as fotos de um evento passa por aqui. O trabalho em segundo
/// plano (análise, seleção, gravação dos XMP) devolve só o que ele fez, e isso
/// é juntado ao evento como ele está agora: o que você decidiu enquanto isso
/// nunca é desfeito.
public extension ImportSession {
    /// Muda algumas fotos e acerta as contagens. Devolve as que mudaram, como
    /// eram antes (para desfazer).
    @discardableResult
    mutating func editPhotos(_ ids: Set<String>, _ change: (inout SessionPhoto) -> Void) -> [SessionPhoto] {
        var before: [SessionPhoto] = []
        var coverChanged = false
        for index in indices(of: ids) {
            let old = photos[index]
            change(&photos[index])
            guard photos[index] != old else { continue }
            summary.replace(old, with: photos[index])
            before.append(old)
            // A capa foi rejeitada, ou uma foto melhor voltou.
            if old.verdict != photos[index].verdict, old.id == summary.cover || old.verdict == .reject { coverChanged = true }
            if old.isHighlight != photos[index].isHighlight { coverChanged = true }
        }
        if coverChanged { summary.cover = EventSummary.cover(of: photos) }
        return before
    }

    /// Acrescenta fotos (as que já estão no evento não se repetem).
    @discardableResult
    mutating func addPhotos(_ ids: [String]) -> Int {
        var known = Set(photos.map(\.id))
        var added = 0
        for id in ids where known.insert(id).inserted {
            photos.append(SessionPhoto(id: id))
            added += 1
        }
        if added > 0 { refreshSummary() }
        return added
    }

    /// Resultado da análise de algumas fotos.
    mutating func merge(analyses: [String: PhotoAnalysis], errors: [String: String] = [:]) {
        for index in photos.indices {
            let id = photos[index].id
            if let analysis = analyses[id] {
                photos[index].analysis = analysis
                photos[index].error = nil
                photos[index].needsAnalysis = nil
            } else if let error = errors[id] {
                // Uma foto que já tinha análise continua com ela.
                if photos[index].analysis == nil { photos[index].error = error }
                photos[index].needsAnalysis = nil
            }
        }
        applyClocks()
        refreshSummary()
    }

    /// Decisão automática e pré-edição calculadas em segundo plano. A sua
    /// escolha em cada foto (mantida, rejeitada, versão) fica como está agora.
    /// - Parameters:
    ///   - decided: fotos com o que foi calculado.
    ///   - plans: false = só a seleção mudou.
    ///   - edited: as que ficam mantidas ou rejeitadas como estão (ver `edited(among:)`).
    mutating func merge(decided: [SessionPhoto], plans: Bool = true, keeping edited: Set<String> = []) {
        let fresh = Dictionary(decided.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in photos.indices {
            guard let photo = fresh[photos[index].id] else { continue }
            photos[index].takeDecision(from: photo, keepingSide: edited.contains(photo.id))
            guard plans else { continue }
            photos[index].setPlan(photo.plan)
            // XMP de versão antiga reconhecido antes de trocar o plano.
            if photos[index].written == nil, let written = photo.written { photos[index].recordWritten(written) }
        }
        refreshSummary()
    }

    /// A edição das escolhidas, calculada em segundo plano. A seleção não muda.
    mutating func mergeEdits(_ edited: [SessionPhoto]) {
        let fresh = Dictionary(edited.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in photos.indices { if let plan = fresh[photos[index].id]?.plan { photos[index].setPlan(plan) } }
        refreshSummary()
    }

    /// As fotos que você não decidiu e que estas contas mudariam de lado
    /// (mantida, destaque ou rejeitada).
    func changingSides(with decided: [SessionPhoto]) -> [String] {
        let fresh = Dictionary(decided.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return photos.filter { photo in
            // Um destaque seu fica mantido de qualquer jeito.
            guard photo.override == nil, photo.highlight != true, let old = photo.decision, var new = fresh[photo.id]?.decision else { return false }
            // O destaque é seu: a conta não muda.
            if photo.highlight != nil { new.isHighlight = old.isHighlight }
            return !old.isOnTheSameSide(as: new)
        }.map(\.id)
    }

    /// Destas, as que você editou no Lightroom. O app não mexe no XMP delas,
    /// então a decisão também fica: ele e o Lightroom dizem sempre o mesmo.
    /// - Parameter known: as que o app já sabia que você editou (vale quando não dá para ler o XMP).
    func edited(among ids: [String], known: Set<String>, fileManager: FileManager = .default) -> Set<String> {
        let ids = Set(ids)
        return Set(photos.filter { photo in
            guard ids.contains(photo.id) else { return false }
            let status = SidecarWriter.status(for: folderURL.file(photo.id), reference: photo.sidecarReference, fileManager: fileManager)
            return status == .missing ? known.contains(photo.id) : !status.isAppOwned
        }.map(\.id))
    }

    /// O que foi gravado nos XMP em segundo plano.
    /// - Parameters:
    ///   - before: as fotos quando a gravação começou.
    ///   - after: as fotos depois dela (com as notas que você deu no Lightroom).
    /// - Returns: decisões que vieram do Lightroom.
    mutating func merge(written after: [SessionPhoto], startedFrom before: [SessionPhoto]) -> [(photoID: String, verdict: Verdict)] {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var fromLightroom: [(photoID: String, verdict: Verdict)] = []
        var changed = false
        for index in photos.indices {
            let id = photos[index].id
            guard let was = old[id], let now = new[id], was != now else { continue }
            changed = true
            // O que está no disco agora.
            photos[index].written = now.written
            photos[index].writtenSidecarHash = now.writtenSidecarHash
            photos[index].alternativeFile = now.alternativeFile
            photos[index].alternativeWritten = now.alternativeWritten
            photos[index].alternativeSidecarHash = now.alternativeSidecarHash
            // Nota dada no Lightroom (só se você não mudou a foto aqui enquanto gravava).
            if now.override != was.override, photos[index].override == was.override {
                photos[index].override = now.override
                photos[index].reviewedInBulk = nil
                if let verdict = now.override { fromLightroom.append((id, verdict)) }
            }
        }
        if changed { refreshSummary() }
        return fromLightroom
    }

    /// Marca as fotos para analisar de novo. A análise e as decisões de agora
    /// continuam valendo até a nova chegar.
    mutating func requestAnalysis(where condition: (SessionPhoto) -> Bool) {
        for index in photos.indices where condition(photos[index]) {
            photos[index].needsAnalysis = photos[index].analysis == nil ? nil : true
            photos[index].error = nil
        }
        refreshSummary()
    }

    /// Até a 0.10, o registro do que foi gravado não dizia o que o app tinha
    /// pedido, e as estrelas que você deu no Lightroom pareciam do app (e eram
    /// trocadas na atualização seguinte). Completa os registros.
    /// - Parameter output: as marcas que o evento usava.
    mutating func completeOldRecords(output: OutputSettings) {
        for index in photos.indices {
            guard let written = photos[index].written, written.appMarks == nil else { continue }
            let wanted = photos[index].wantedMarks(output)
            var marks = WrittenSidecar.Marks(rating: written.rating, label: written.label)
            // Uma mantida com outras estrelas: foi você. (Rejeitada com 1 estrela
            // é marca antiga do próprio app.)
            if let stars = written.rating, stars > 0, let asked = wanted.rating, asked > 0 { marks.rating = asked }
            if written.label?.lowercased() != "red" { marks.label = wanted.label }
            photos[index].written?.appMarks = marks
        }
    }

    /// Tira da fila de revisão as fotos que faltam, do jeito que estão. Elas
    /// ficam travadas, mas não ensinam a seleção. Devolve como eram.
    @discardableResult
    mutating func markRestReviewed() -> [SessionPhoto] {
        let ids = Set(photos.filter { $0.override == nil && $0.isDecided }.map(\.id))
        return editPhotos(ids) { photo in
            photo.override = photo.verdict
            photo.reviewedInBulk = true
        }
    }
}
