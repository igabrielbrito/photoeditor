import Foundation
import PhotoEditorCore

/// O que o app põe em ordem antes de abrir os seus eventos.
public struct Preparation: Equatable, Sendable {
    public enum Work: Sendable {
        /// Os eventos das versões antigas passam para o formato novo.
        case converting
        /// Os dados do Dev vêm para a versão final.
        case bringing
        /// O Dev está aberto: os dados só vêm quando ele fechar.
        case waiting
        /// Outra cópia deste app está aberta, com os mesmos dados.
        case otherCopy
    }

    public var work: Work
    public var done: Int
    public var total: Int

    public init(_ work: Work = .converting, done: Int = 0, total: Int = 0) {
        self.work = work
        self.done = done
        self.total = total
    }

    /// Sem eventos antigos, não há o que mostrar.
    public var isShown: Bool { work != .converting || total > 0 }
    /// Está esperando você fechar um app, sem nada em andamento.
    public var isWaiting: Bool { work == .waiting || work == .otherCopy }

    public var title: String {
        switch work {
        case .converting: return tr("Preparando os seus eventos para a versão nova…")
        case .bringing: return tr("Trazendo os seus dados do PhotoEditor Dev…")
        case .waiting: return tr("Feche o PhotoEditor Dev para continuar")
        case .otherCopy: return tr("Feche a outra cópia do app para continuar")
        }
    }

    public var detail: String {
        let count = tr("\(Format.number(min(done + 1, max(total, 1)))) de \(Format.number(max(total, 1)))")
        switch work {
        case .converting: return tr("\(count). Uma cópia de tudo ficou guardada antes.")
        case .bringing: return tr("\(count). Os originais continuam lá.")
        case .waiting: return tr("Os seus perfis, eventos e o que o app aprendeu vêm para cá assim que ele fechar.")
        case .otherCopy: return tr("Ela usa os mesmos dados, e uma gravaria por cima da outra. Os seus eventos abrem aqui assim que ela fechar.")
        }
    }
}

public extension AppModel {
    /// - Parameter prepareDemo: preenche o app com os dados de exemplo (modo demonstração).
    func start(prepareDemo: ((AppModel) -> Void)? = nil) {
        guard !started else { return }
        started = true
        log.write("abriu \(place.name) \(place.version) (\(place.build))")
        guard !safety.isFromNewerVersion else {
            dataIsNewer = true
            log.write("os dados são de uma versão mais nova")
            return
        }
        let format = safety.storedFormat()
        profiles = profileStore.loadOrCreateDefault()
        if let prepareDemo {
            // O exemplo preenche tudo por conta própria (sem ler nada do disco depois).
            prepareDemo(self)
            isReady = true
            return
        }
        for profile in profiles { loadKnowledge(of: profile.id) }
        sessions = sessionStore.loadIndex().map(Self.afterRestart)
        // Quem já tem eventos não precisa dos passos da primeira vez.
        if !sessions.isEmpty { finishSetup() }
        refreshCards(announce: false)
        refreshLightroomState()
        startWork = Task { await finishStart(format: format) }
    }

    /// Espera o app terminar de abrir (usado nos testes).
    func waitForStart() async { await startWork?.value }
    /// Espera o que ele põe em dia depois de abrir (usado nos testes).
    func waitForCatchUp() async { await catchUpWork?.value }
}

extension AppModel {
    /// O app foi fechado (ou caiu) no meio de uma importação: dá para continuar.
    nonisolated static func afterRestart(_ session: ImportSession) -> ImportSession {
        var session = session
        if session.status == .copying || session.status == .analyzing {
            session.status = session.wasFinished ? .ready : .paused
        }
        return session
    }

    private func finishStart(format: Int?) async {
        let begin = Date()
        let isConverted = await convertOldData(format: format)
        for profile in profiles { await knowledgeLoads.wait(for: profile.id) }
        let safety = safety, version = "\(place.name) \(place.version)"
        await Disk.run {
            if isConverted { try? safety.recordFormat(app: version) }
            safety.dailyBackup()
            Self.removeOldBackups(safety)
        }
        await removeUnusedThumbnails()
        showProblems()
        isReady = true
        preparing = nil
        log.write("pronto em \(String(format: "%.1f", Date().timeIntervalSince(begin))) s, com \(sessions.count) eventos")
        if case let .session(id)? = selection { opened(id) }
        catchUpWork = Task { [weak self] in await self?.catchUp() }
        findLessonsLater()
    }

    // MARK: - Dados das versões antigas

    /// Eventos de até a 0.10 eram um arquivo só, enorme. Cada um é convertido
    /// com uma cópia do original guardada, e as suas revisões passam para o perfil.
    /// - Returns: false = ainda falta algum (tenta de novo da próxima vez).
    private func convertOldData(format: Int?) async -> Bool {
        let store = sessionStore, safety = safety, profileStore = profileStore
        let old = await Disk.run(on: Disk.sessions) { store.legacyEvents() }
        guard !old.isEmpty || format == 1 else { return true }
        preparing = Preparation(done: 0, total: old.count)
        // Com tudo já convertido, foi a versão anterior que gravou de novo.
        log.write("passando \(old.count) eventos para o formato novo\(format == 1 ? "" : " (a versão anterior foi usada depois desta)")")

        // Antes de mudar qualquer coisa, uma cópia de tudo.
        let backup: URL
        do {
            let reason = "antes da \(place.version)"
            backup = try await Disk.run { Result { try safety.backUpProfiles(reason: reason) } }.get() ?? safety.backupsFolder
        } catch {
            log.write("não fez a cópia de segurança: \(error.localizedDescription)")
            preparing = nil
            alert = AppAlert(
                title: tr("Os seus eventos ainda não foram abertos"),
                message: tr("Antes de passar os seus dados para esta versão, o app guarda uma cópia, e não deu: \(error.localizedDescription)\n\nNada foi alterado. Libere espaço no Mac e abra o app de novo.")
            )
            return false
        }

        let owners = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let feedback = await Disk.run { owners.mapValues { profileStore.loadLegacyFeedback(for: $0.id) } }
        var failed = 0
        for (index, id) in old.enumerated() {
            preparing = Preparation(done: index, total: old.count)
            let events = backup.appendingPathComponent("Sessions", isDirectory: true)
            let converted = await Disk.run(on: Disk.sessions) {
                store.convertLegacy(id, backup: events, isLate: format != 1) { session in
                    Self.prepare(&session, owner: owners[session.profileID], feedback: feedback[session.profileID] ?? [], reviews: profileStore)
                }
            }
            if let converted {
                sessions.removeAll { $0.id == id }
                insert(converted)
            } else if await Disk.run(on: Disk.sessions, { store.legacyEvents().contains(id) }) {
                failed += 1
            }
        }
        preparing = Preparation(done: old.count, total: old.count)
        guard failed == 0 else {
            log.write("\(failed) eventos não foram convertidos")
            alert = AppAlert(
                title: failed == 1 ? tr("Um evento não abriu nesta versão") : tr("\(failed) eventos não abriram nesta versão"),
                message: tr("O original está guardado e nada foi perdido. O app tenta de novo na próxima vez que abrir. Confira se há espaço livre no Mac.")
            )
            return false
        }

        // As revisões dos eventos que já saíram da lista também continuam valendo.
        let known = Set(sessions.map(\.id))
        for profile in profiles {
            let id = profile.id, items = feedback[id] ?? []
            await Disk.run {
                for reviews in EventReviews.fromFeedback(items, excluding: known) { try? profileStore.saveReviews(reviews, for: id) }
                profileStore.removeLegacyFeedback(for: id)
            }
            // As estrelas novas valem para os próximos eventos.
            if profile.output.needsRatingsUpdate {
                var updated = profile
                updated.output = profile.output.updatedToCurrentRatings()
                save(updated)
            }
            await learnFromReviews(profileID: id)
        }
        return true
    }

    /// O evento guarda as próprias escolhas, com as estrelas que ele já tem, e
    /// as revisões dele vão para o perfil.
    nonisolated private static func prepare(_ session: inout ImportSession, owner: Profile?, feedback: [CullFeedback], reviews store: ProfileStore) {
        session = afterRestart(session)
        guard let owner else { return }
        session.output = owner.output
        session.profileSnapshot = owner
        session.completeOldRecords(output: owner.output)
        let own = feedback.filter { $0.sessionID == session.id }
        // "Marcar todas como revisadas" gravava a resposta do app como se fosse sua.
        let bulk = EventReviews.markedInBulk(own)
        session.editPhotos(bulk) { photo in
            if photo.override == photo.decision?.verdict { photo.reviewedInBulk = true }
        }
        let reviews = EventReviews(session, previous: EventReviews.fromFeedback(own, excluding: []).first)
        if !reviews.photos.isEmpty { try? store.saveReviews(reviews, for: owner.id) }
    }

    func insert(_ session: ImportSession) {
        let index = sessions.firstIndex { $0.createdAt < session.createdAt } ?? sessions.endIndex
        sessions.insert(session, at: index)
    }

    // MARK: - Limpeza

    /// Por quanto tempo ficam as cópias que o app faz sozinho antes de trocar ou apagar algo.
    nonisolated static let backupDays = 30

    /// Pasta para o que saiu do app (com a data no nome, para saber quando pode ir embora).
    func newRemovedFolder() -> URL {
        safety.backupsFolder.appendingPathComponent("Removidos/\(Self.stamp())", isDirectory: true)
    }

    /// Pasta nova para guardar os XMP que você editou no Lightroom, antes de trocar.
    func newEditBackup(for id: UUID) -> URL {
        safety.backupsFolder.appendingPathComponent("XMP/\(Self.stamp()) \(id.uuidString)", isDirectory: true)
    }

    /// Milésimos de segundo: nunca se repete nem depende do fuso.
    nonisolated private static func stamp(_ date: Date = Date()) -> String { String(Int(date.timeIntervalSince1970 * 1000)) }

    nonisolated static func removeOldBackups(_ safety: DataSafety, now: Date = Date(), fileManager: FileManager = .default) {
        let limit = now.addingTimeInterval(-Double(backupDays) * 86_400)
        func contents(_ folder: URL) -> [URL] { (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        for name in ["Removidos", "XMP"] {
            for item in contents(safety.backupsFolder.appendingPathComponent(name)) {
                guard let milliseconds = Double(item.lastPathComponent.prefix { $0 != " " }), Date(timeIntervalSince1970: milliseconds / 1000) < limit else { continue }
                try? fileManager.removeItem(at: item)
            }
        }
        // Os eventos no formato antigo ocupam bastante espaço; os perfis da mesma cópia ficam.
        for backup in safety.backups() where backup.date < limit {
            let events = backup.url.appendingPathComponent("Sessions", isDirectory: true)
            if fileManager.fileExists(atPath: events.path) { try? fileManager.removeItem(at: events) }
        }
    }

    /// Miniaturas de eventos que não estão mais no app.
    private func removeUnusedThumbnails() async {
        let known = Set(sessions.map { $0.id.uuidString }), folder = place.thumbnails(for: UUID()).deletingLastPathComponent(), removed = safety.backupsFolder.appendingPathComponent("Removidos")
        await Disk.run {
            let fileManager = FileManager.default
            let kept = Set(((try? fileManager.contentsOfDirectory(at: removed, includingPropertiesForKeys: nil)) ?? []).flatMap { (try? fileManager.contentsOfDirectory(atPath: $0.path)) ?? [] })
            for item in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                let name = item.lastPathComponent
                guard UUID(uuidString: name) != nil, !known.contains(name), !kept.contains(name) else { continue }
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
