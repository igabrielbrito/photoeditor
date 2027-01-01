import Foundation

/// A mesma foto, exportada mais de uma vez.
public struct ExportGroup: Identifiable, Equatable, Sendable {
    /// Por que o app não decide sozinho.
    public enum Question: Equatable, Sendable {
        /// Cada uma tem uma edição: uma delas é a que vale.
        case edits
        /// A mesma edição, em outro tamanho ou formato.
        case sizes
        /// Sem os dados da câmera, só dá para dizer que parecem iguais.
        case lookalikes
    }

    public var id: String { photos[0].path }
    /// Da primeira exportada à última.
    public var photos: [ExportedPhoto]
    /// nil = são todas iguais: a primeira fica.
    public var question: Question?
    /// Cópias iguais de outra deste grupo: podem sair.
    public var extras: Set<String>
    /// A que o app deixaria, se for para ficar uma só.
    public var suggested: String

    /// Tudo sai, menos a sugerida.
    public var allButSuggested: Set<String> { Set(photos.map(\.path)).subtracting([suggested]) }
}

/// Procura, numa pasta de exportação, as fotos que saíram mais de uma vez.
///
/// O nome do arquivo não basta: o Lightroom numera as repetidas ("-2"), e cada
/// entrega pode ter outro nome. O app compara o que o Lightroom grava na foto (o
/// arquivo de origem, a hora até a fração do segundo, a câmera e os ajustes) e a
/// própria imagem. Fotos de uma rajada não são repetidas, nem a versão em preto e
/// branco de uma foto colorida: as duas são entregas suas.
public enum ExportCheck {
    /// - Parameter sameBytes: os dois arquivos são idênticos? (Só é perguntado quando eles parecem iguais.)
    public static func groups(_ photos: [ExportedPhoto], sameBytes: (ExportedPhoto, ExportedPhoto) -> Bool = { _, _ in false }) -> [ExportGroup] {
        let photos = photos.sorted(by: isFirst)
        var sure = Sets(photos.count), maybe = Sets(photos.count)
        for (a, b) in candidates(photos) {
            switch relation(photos[a], photos[b], sameBytes: sameBytes) {
            case .same:
                sure.join(a, b)
                maybe.join(a, b)
            case .maybe: maybe.join(a, b)
            case .different: break
            }
        }
        return maybe.groups.filter { $0.count > 1 }.map { members in
            group(members.map { (photo: photos[$0], shot: sure.root($0)) })
        }
        .sorted { ($0.photos[0].taken ?? "9", $0.id) < ($1.photos[0].taken ?? "9", $1.id) }
    }

    /// A primeira exportada; no mesmo instante, a de nome mais curto ("IMG_1" antes de "IMG_1-2").
    private static func isFirst(_ a: ExportedPhoto, _ b: ExportedPhoto) -> Bool {
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        if a.stem.count != b.stem.count { return a.stem.count < b.stem.count }
        return a.path < b.path
    }

    /// - Parameter members: `shot` é igual nas que são a mesma foto com certeza.
    private static func group(_ members: [(photo: ExportedPhoto, shot: Int)]) -> ExportGroup {
        // Separa as que são cópias uma da outra; de cada uma dessas pilhas, fica a primeira.
        var piles: [(shot: Int, photos: [ExportedPhoto])] = []
        for (photo, shot) in members {
            if let index = piles.firstIndex(where: { $0.shot == shot && isCopy(photo, of: $0.photos[0]) }) {
                piles[index].photos.append(photo)
            } else {
                piles.append((shot, [photo]))
            }
        }
        let photos = members.map(\.photo), kept = piles.map { $0.photos[0] }
        let extras = Set(piles.flatMap { $0.photos.dropFirst().map(\.path) })
        let largest = kept.dropFirst().reduce(kept[0]) { $1.width * $1.height > $0.width * $0.height ? $1 : $0 }
        var question: ExportGroup.Question?, suggested = largest
        if kept.count == 1 {
            suggested = kept[0]
        } else if Set(piles.map(\.shot)).count > 1 {
            question = .lookalikes
        } else if kept.dropFirst().allSatisfy({ sameEdit($0, kept[0]) }) {
            question = .sizes
        } else {
            // A última edição é a que vale.
            question = .edits
            suggested = kept[kept.count - 1]
        }
        return ExportGroup(photos: photos, question: question, extras: extras, suggested: suggested.path)
    }

    /// A mesma foto com a mesma edição, no mesmo tamanho e formato.
    static func isCopy(_ a: ExportedPhoto, of b: ExportedPhoto) -> Bool {
        a.format == b.format && a.width == b.width && a.height == b.height && sameEdit(a, b)
    }

    static func sameEdit(_ a: ExportedPhoto, _ b: ExportedPhoto) -> Bool {
        if let settings = a.settings, let other = b.edit, !DevelopComparison.matches(settings, fingerprint: other) { return false }
        return looksSame(a, b)
    }

    private static func looksSame(_ a: ExportedPhoto, _ b: ExportedPhoto) -> Bool {
        guard let look = a.look, let other = b.look, abs(a.aspect - b.aspect) <= 0.015 * max(a.aspect, b.aspect) else { return false }
        return look.matches(other)
    }

    // MARK: - É a mesma foto?

    enum Relation { case same, maybe, different }

    /// Uma é a versão em preto e branco da outra?
    static func isColorVersion(_ a: ExportedPhoto, _ b: ExportedPhoto) -> Bool {
        if let mine = a.settings, let other = b.settings, Monochrome.isMonochrome(mine) != Monochrome.isMonochrome(other) { return true }
        guard let look = a.look, let other = b.look else { return false }
        return look.isColorVersion(of: other)
    }

    static func relation(_ a: ExportedPhoto, _ b: ExportedPhoto, sameBytes: (ExportedPhoto, ExportedPhoto) -> Bool) -> Relation {
        guard !isColorVersion(a, b) else { return .different }
        let sameID = a.originalID != nil && a.originalID == b.originalID
        let sameRaw: Bool? = a.rawName.flatMap { raw in b.rawName.map { $0.lowercased() == raw.lowercased() } }
        if let time = a.taken, let other = b.taken {
            guard time == other, !conflict(a.camera, b.camera), !conflict(a.serial, b.serial) else { return .different }
            // Outro arquivo da câmera, no mesmo segundo: é a rajada.
            if sameRaw == false || conflict(a.fraction, b.fraction) { return .different }
            if sameID || sameRaw == true || (a.fraction != nil && b.fraction != nil) || isCopyName(a.stem, b.stem) { return .same }
        } else if sameID, sameRaw == true || resembles(a, b) {
            // (Um modelo do Photoshop dá o mesmo número a artes diferentes.)
            return .same
        }
        guard looksSame(a, b), a.look?.hasDetail == true else { return .different }
        if isCopyName(a.stem, b.stem) || (a.bytes == b.bytes && a.bytes > 0 && sameBytes(a, b)) { return .same }
        return .maybe
    }

    private static func conflict(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return a != b
    }

    private static func resembles(_ a: ExportedPhoto, _ b: ExportedPhoto) -> Bool {
        guard let look = a.look, let other = b.look else { return false }
        return look.resembles(other)
    }

    /// O mesmo nome, ou o que o Lightroom e o Finder dão a uma cópia: "IMG_0001-2",
    /// "IMG_0001 2", "IMG_0001 (2)", "IMG_0001 copy". Só vale com o nome da câmera:
    /// em "Culto-2", o número é de outra foto.
    static func isCopyName(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.count <= b.count ? (a.lowercased(), b.lowercased()) : (b.lowercased(), a.lowercased())
        guard short.count == 8, short.suffix(4).allSatisfy(\.isNumber), !short.contains(where: { "- ".contains($0) }), long.hasPrefix(short) else { return false }
        let rest = long.dropFirst(short.count)
        if rest.isEmpty { return true }
        let word = String(rest).folding(options: .diacriticInsensitive, locale: nil)
        if word.hasPrefix(" copy") || word.hasPrefix(" copia") { return true }
        guard let mark = rest.first, "- (".contains(mark) else { return false }
        let number = rest.filter(\.isNumber)
        return (1...2).contains(number.count) && rest.allSatisfy { $0.isNumber || "- ()".contains($0) }
    }

    // MARK: - Quem comparar com quem

    /// Só os pares que podem ser a mesma foto: comparar todas com todas levaria
    /// muito tempo numa pasta com milhares.
    private static func candidates(_ photos: [ExportedPhoto]) -> [(Int, Int)] {
        var pairs: [(Int, Int)] = []
        func add(_ members: [Int]) {
            for (offset, a) in members.enumerated() { for b in members[(offset + 1)...] { pairs.append((a, b)) } }
        }
        Dictionary(grouping: photos.indices.filter { photos[$0].taken != nil }) { photos[$0].taken }.values.forEach(add)
        // Sem a hora, só as que têm quase a mesma luz média.
        let byLight = photos.indices.compactMap { index in photos[index].look.map { (index: index, mean: $0.mean) } }.sorted { ($0.mean, $0.index) < ($1.mean, $1.index) }
        for (offset, a) in byLight.enumerated() {
            for b in byLight[(offset + 1)...] {
                if b.mean - a.mean > PhotoLook.tolerance { break }
                if photos[a.index].taken == nil || photos[b.index].taken == nil { pairs.append((a.index, b.index)) }
            }
        }
        // O número que o Lightroom dá ao original, mesmo com outra luz.
        for members in Dictionary(grouping: photos.indices.filter { photos[$0].originalID != nil }, by: { photos[$0].originalID }).values {
            for (offset, a) in members.enumerated() {
                for b in members[(offset + 1)...] where photos[a].taken == nil || photos[b].taken == nil { pairs.append((a, b)) }
            }
        }
        return pairs
    }

    /// Junta os pares em grupos.
    private struct Sets {
        private var parent: [Int]

        init(_ count: Int) { parent = Array(0..<count) }

        mutating func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }

        mutating func join(_ a: Int, _ b: Int) {
            let a = root(a), b = root(b)
            if a != b { parent[max(a, b)] = min(a, b) }
        }

        var groups: [[Int]] {
            var copy = self, result: [Int: [Int]] = [:]
            for index in parent.indices { result[copy.root(index), default: []].append(index) }
            return Array(result.values)
        }
    }
}
