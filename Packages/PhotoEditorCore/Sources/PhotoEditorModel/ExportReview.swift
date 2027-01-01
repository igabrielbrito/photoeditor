import Foundation
import PhotoEditorCore

/// A conferência de uma pasta de exportação: o que o app achou e o que vai sair.
public struct ExportReview: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        /// Ainda sem pasta.
        case empty
        case reading(done: Int, total: Int)
        case ready
        /// A pasta não está no lugar (um disco desligado, por exemplo).
        case missing
        /// É um cartão da câmera: o app nunca apaga nada dele.
        case onCard
    }

    public var folder: URL?
    public var stage = Stage.empty
    /// Quantas fotos foram conferidas.
    public var photos = 0
    public var groups: [ExportGroup] = []
    /// Estão só na nuvem: ler cada uma esperaria o download.
    public var onlyInCloud = 0
    public var unreadable = 0
    /// Quantas foram para o Lixo agora há pouco.
    public var removed = 0
    /// O que você mudou: true = sai.
    private var choices: [String: Bool] = [:]

    public init(folder: URL? = nil) { self.folder = folder }

    public var isReading: Bool {
        if case .reading = stage { return true }
        return false
    }

    /// Cópias iguais: o app já marcou as que saem.
    public var copies: [ExportGroup] { groups.filter { $0.question == nil } }
    /// Cada uma tem uma diferença: quem decide é você.
    public var questions: [ExportGroup] { groups.filter { $0.question != nil } }

    // MARK: - O que sai

    public func leaves(_ path: String, in group: ExportGroup) -> Bool { choices[path] ?? group.extras.contains(path) }

    /// As fotos de um grupo que saem. Nunca são todas.
    public func leaving(_ group: ExportGroup) -> [ExportedPhoto] {
        let out = group.photos.filter { leaves($0.path, in: group) }
        return out.count < group.photos.count ? out : out.filter { $0.path != group.suggested }
    }

    public var leaving: [ExportedPhoto] { groups.flatMap { leaving($0) } }

    /// Marca para sair, ou deixa ficar.
    /// - Returns: false = é a última que fica, e uma sempre fica.
    @discardableResult
    public mutating func toggle(_ path: String, in group: ExportGroup) -> Bool {
        let out = Set(leaving(group).map(\.path))
        guard out.contains(path) || out.count + 1 < group.photos.count else { return false }
        set(group, leaving: out.symmetricDifference([path]))
        return true
    }

    public mutating func keepOnly(_ path: String, in group: ExportGroup) {
        set(group, leaving: Set(group.photos.map(\.path)).subtracting([path]))
    }

    /// Nos grupos em que o app pergunta, fica só a sugerida.
    public mutating func keepSuggested() {
        for group in questions { set(group, leaving: group.allButSuggested) }
    }

    /// Nos grupos em que o app pergunta, só saem as cópias iguais.
    public mutating func keepAll() {
        for group in questions { set(group, leaving: group.extras) }
    }

    /// Já fica só a sugerida em todos eles?
    public var keepsSuggested: Bool { questions.allSatisfy { Set(leaving($0).map(\.path)) == $0.allButSuggested } }

    private mutating func set(_ group: ExportGroup, leaving: Set<String>) {
        for photo in group.photos { choices[photo.path] = leaving.contains(photo.path) }
    }

    /// Um resultado novo. O que você já tinha escolhido continua, nos grupos que não mudaram.
    mutating func show(_ found: [ExportGroup]) {
        let before = Set(groups.map { Set($0.photos.map(\.path)) })
        let same = found.filter { before.contains(Set($0.photos.map(\.path))) }
        let kept = Set(same.flatMap { $0.photos.map(\.path) })
        choices = choices.filter { kept.contains($0.key) }
        groups = found
    }

    // MARK: - Textos

    /// "Entrega de Natal"
    public var folderName: String { folder?.lastPathComponent ?? "" }

    /// "12 fotos vão para o Lixo · 143 MB"
    public var leavingText: String {
        let out = leaving
        let size = Format.size(out.reduce(0) { $0 + $1.bytes })
        switch out.count {
        case 0: return tr("Nenhuma foto marcada")
        case 1: return tr("1 foto vai para o Lixo · \(size)")
        default: return tr("\(Format.photos(out.count)) vão para o Lixo · \(size)")
        }
    }

    /// "812 fotos conferidas"
    public var checkedText: String {
        photos == 1 ? tr("1 foto conferida") : tr("\(Format.photos(photos)) conferidas")
    }

    /// O que ficou de fora da conferência (nil = nada).
    public var leftOutText: String? {
        var parts: [String] = []
        if onlyInCloud == 1 { parts.append(tr("1 foto está só na nuvem e ficou de fora. Baixe no Finder e confira de novo.")) }
        if onlyInCloud > 1 { parts.append(tr("\(Format.photos(onlyInCloud)) estão só na nuvem e ficaram de fora. Baixe no Finder e confira de novo.")) }
        if unreadable == 1 { parts.append(tr("1 arquivo não abriu.")) }
        if unreadable > 1 { parts.append(tr("\(Format.number(unreadable)) arquivos não abriram.")) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// "12 fotos foram para o Lixo. ⌘Z traz de volta."
    public var removedText: String? {
        switch removed {
        case 0: return nil
        case 1: return tr("1 foto foi para o Lixo. ⌘Z traz de volta.")
        default: return tr("\(Format.photos(removed)) foram para o Lixo. ⌘Z traz de volta.")
        }
    }
}

public extension ExportGroup {
    /// "IMG_0001 · 19:32:05"
    var title: String {
        let first = photos[0]
        guard let time = first.takenAt else { return first.stem }
        return "\(first.stem) · \(Format.exactTime(time))"
    }

    var reason: String {
        switch question {
        case nil: return photos.count == 2 ? tr("Exportada 2 vezes, igual") : tr("Exportada \(Format.number(photos.count)) vezes, igual")
        case .edits: return tr("Cada uma com uma edição")
        case .sizes: return tr("A mesma edição, em outro tamanho ou formato")
        case .lookalikes: return tr("Parecem a mesma foto, mas sem os dados da câmera não dá para ter certeza")
        }
    }
}

public extension ExportedPhoto {
    /// "5.472 × 3.648 · 12 MB"
    var sizeText: String {
        let size = Format.size(bytes)
        return width > 0 ? "\(Format.number(width)) × \(Format.number(height)) · \(size)" : size
    }
}

/// Uma foto exportada que o app mandou para o Lixo.
public struct TrashedExport: Equatable, Sendable {
    public var file: URL
    public var trashed: URL
    /// A que ficou no lugar dela.
    public var kept: URL
}
