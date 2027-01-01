import Foundation
import PhotoEditorCore

/// A "impressão digital" que diz se duas fotos se parecem é uma conta do
/// macOS. O app fica sempre na mesma. Se um dia o macOS deixar de fazê-la, as
/// fotos que o app já conhece ganham a conta nova em segundo plano, a partir
/// das miniaturas, sem analisar tudo de novo.
extension AppModel {
    /// O que ficou para depois de abrir: trabalhos que pararam no meio, exemplos
    /// com a conta antiga e perfis treinados com outros exemplos que não os de
    /// agora (ou que tiveram a precisão medida por uma versão antiga do app).
    func catchUp() async {
        await finishPendingWork()
        var retrain: [UUID] = []
        for id in profiles.map(\.id) {
            let changed = await refreshExamplePrints(of: id), report = reports[id]
            if changed || report?.isOutdated == true || report?.exampleCount != exampleCounts[id] { retrain.append(id) }
        }
        for id in retrain where (exampleCounts[id] ?? 0) >= LearningTrainer.minimumExamples || hasTraining(id) {
            log.write("treinar com o que mudou no perfil")
            await trainWhenIdle(id)
        }
    }

    /// O perfil já foi treinado com as suas edições.
    func hasTraining(_ id: UUID) -> Bool { models[id] != nil || reports[id] != nil }

    /// Treina sem avisar: um perfil de cada vez, e nunca no meio de uma importação.
    func trainWhenIdle(_ id: UUID) async {
        while training != nil || learning != nil || !running.isEmpty {
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
        }
        guard profile(id) != nil else { return }
        training = TrainingState(profileID: id, stage: tr("Preparando"), fraction: 0)
        await trainNow(profileID: id, announce: false, notify: false)
    }

    /// - Returns: true = algum exemplo mudou.
    private func refreshExamplePrints(of id: UUID) async -> Bool {
        let store = profileStore, analyzer = tools.analyzer(nil, false, true, true)
        // Perguntar a versão ao Vision pode demorar na primeira vez: nunca com a janela esperando.
        let (revision, old) = await Disk.run { () -> (Int, [ExampleRecord]) in
            let revision = analyzer.printRevision
            guard store.examplesInfo(for: id).prints?.keys.contains(where: { $0 != revision }) == true else { return (revision, []) }
            return (revision, store.loadExamples(for: id).filter { !$0.hasPrint(revision: revision) })
        }
        guard !old.isEmpty else { return false }
        let images = Dictionary(old.map { ($0.id, pictures(of: $0)) }, uniquingKeysWith: { first, _ in first })
        let fresh = await Self.prints(of: images, with: analyzer)
        log.write("impressão digital refeita em \(fresh.count) de \(old.count) exemplos")
        guard !fresh.isEmpty else { return false }
        let isSaved = await Disk.run { (try? store.updatePrints(fresh, revision: revision, for: id)) != nil }
        await reloadKnowledge(of: id)
        return isSaved
    }

    /// Onde procurar a imagem de um exemplo: a miniatura do evento ou o original.
    private func pictures(of example: ExampleRecord) -> [URL] {
        var urls: [URL] = []
        if let event = example.sessionID {
            let folder = session(event).map { $0.folderURL.path + "/" }
            let path = example.originalPath.flatMap { path in folder.flatMap { path.hasPrefix($0) ? String(path.dropFirst($0.count)) : nil } }
            urls.append(thumbnail(path ?? example.fileName, in: event))
        }
        if let path = example.originalPath { urls.append(URL(fileURLWithPath: path)) }
        return urls
    }

    /// As fotos de um evento aberto.
    func refreshPrints(ofEvent id: UUID) async {
        let analyzer = tools.analyzer(nil, false, true, true)
        let revision = await Disk.run { analyzer.printRevision }
        guard let session = session(id), session.isLoaded, !isBusy(id), !refreshingPrints.contains(id) else { return }
        let old = session.photos.filter { photo in
            photo.analysis.map { $0.featurePrint?.isEmpty == false && !$0.hasPrint(revision: revision) } ?? false
        }
        guard !old.isEmpty else { return }
        refreshingPrints.insert(id)
        defer { refreshingPrints.remove(id) }
        let images = Dictionary(uniqueKeysWithValues: old.map { ($0.id, [thumbnail($0.id, in: id), session.folderURL.file($0.id)]) })
        let fresh = await Self.prints(of: images, with: analyzer)
        log.write("impressão digital refeita em \(fresh.count) de \(old.count) fotos do evento")
        guard !fresh.isEmpty else { return }
        update(id) { session in
            session.editPhotos(Set(fresh.keys)) { photo in
                var analysis = photo.analysis
                analysis?.featurePrint = fresh[photo.id]
                analysis?.printRevision = revision
                photo.analysis = analysis
            }
        }
    }

    /// Duas por vez, sem pressa. Quem não tem mais nenhuma imagem fica como está.
    private nonisolated static func prints(of images: [String: [URL]], with analyzer: any PhotoAnalyzing) async -> [String: [Float]] {
        await withTaskGroup(of: (String, [Float]?).self) { group in
            var waiting = images.sorted { $0.key < $1.key }[...]
            var result: [String: [Float]] = [:]
            func startNext() {
                guard let (id, urls) = waiting.popFirst() else { return }
                group.addTask(priority: .utility) {
                    let work = await HeavyWork.run(timeout: 60, quality: .utility) { () -> [Float]? in
                        for url in urls where FileManager.default.fileExists(atPath: url.path) {
                            if let print = analyzer.featurePrint(of: url) { return print }
                        }
                        return nil
                    }
                    guard case let .finished(print) = work else { return (id, nil) }
                    return (id, print)
                }
            }
            for _ in 0..<2 { startNext() }
            while let (id, print) = await group.next() {
                startNext()
                result[id] = print
            }
            return result
        }
    }
}
