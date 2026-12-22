import Foundation

/// Uma versão do app publicada no GitHub.
public struct AppRelease: Equatable, Sendable {
    public var version: String
    public var build: Int
    public var assetName: String
    /// Link público do arquivo.
    public var downloadURL: URL
    public var size: Int?
    /// SHA-256 que o GitHub calculou quando o arquivo foi publicado (64 dígitos em hexadecimal).
    public var checksum: String?
    /// O que mudou nesta versão.
    public var notes: [ReleaseNote]

    public init(version: String, build: Int, assetName: String, downloadURL: URL, size: Int? = nil, checksum: String? = nil, notes: [ReleaseNote] = []) {
        self.version = version
        self.build = build
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.size = size
        self.checksum = checksum
        self.notes = notes
    }

    /// O arquivo baixado é exatamente o que foi publicado? Sem o código do
    /// GitHub para comparar, a resposta é não.
    public func accepts(sha256: String) -> Bool {
        guard let checksum else { return false }
        return checksum == sha256.lowercased()
    }
}

/// Uma parte das novidades: um título e os itens dele.
public struct ReleaseNote: Equatable, Sendable, Identifiable {
    public var title: String
    /// Um texto por item, ainda com o negrito do Markdown (`**assim**`).
    public var items: [String]

    public init(title: String, items: [String] = []) {
        self.title = title
        self.items = items
    }

    public var id: String { title }

    /// Título da parte da página da versão que o app mostra.
    static let heading = "## O que mudou"

    /// Lê as novidades do texto da release: o que vem depois de "## O que
    /// mudou", até o próximo título desse nível ou uma linha divisória.
    public static func read(_ body: String?) -> [ReleaseNote] {
        guard let body else { return [] }
        var notes: [ReleaseNote] = []
        var isInside = false
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == heading { isInside = true; continue }
            guard isInside, !line.isEmpty else { continue }
            if line.hasPrefix("## ") || line == "---" { break }
            if line.hasPrefix("### ") {
                notes.append(ReleaseNote(title: String(line.dropFirst(4))))
            } else if line.hasPrefix("- ") {
                if notes.isEmpty { notes.append(ReleaseNote(title: "")) }
                notes[notes.count - 1].items.append(String(line.dropFirst(2)))
            } else if let last = notes.last?.items.last, !notes.isEmpty {
                notes[notes.count - 1].items[notes[notes.count - 1].items.count - 1] = last + " " + line
            }
        }
        return notes.filter { !$0.items.isEmpty }
    }
}

/// Lê as versões publicadas e decide se há uma mais nova.
///
/// Os arquivos do CI se chamam `<App>-<versão>-build<n>-sdk<m>.zip`, por
/// exemplo `PhotoEditor-Dev-0.4.0-build25-sdk27.zip`.
public enum UpdateCatalog {
    public struct Parsed: Equatable, Sendable {
        public var appName: String
        public var version: String
        public var build: Int
        public var variant: String
    }

    /// "PhotoEditor-Dev-0.3.0-build18-sdk27.zip" → ("PhotoEditor-Dev", "0.3.0", 18, "sdk27").
    public static func parse(assetName: String) -> Parsed? {
        guard assetName.hasSuffix(".zip") else { return nil }
        let parts = assetName.dropLast(4).split(separator: "-").map(String.init)
        // ... nome (pode ter hífens), versão, build<n>, variante
        guard parts.count >= 4,
              let buildPart = parts.dropLast().last, buildPart.hasPrefix("build"),
              let build = Int(buildPart.dropFirst(5)) else { return nil }
        let version = parts[parts.count - 3]
        let numbers = version.split(separator: ".")
        guard numbers.count >= 2, numbers.allSatisfy({ Int($0) != nil }) else { return nil }
        let name = parts.dropLast(3).joined(separator: "-")
        guard !name.isEmpty else { return nil }
        return Parsed(appName: name, version: version, build: build, variant: parts[parts.count - 1])
    }

    /// Compara versão (número por número) e depois o build.
    public static func isNewer(version: String, build: Int, than currentVersion: String, currentBuild: Int) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = currentVersion.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return build > currentBuild
    }

    struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            var name: String
            var browser_download_url: URL
            var size: Int?
            var digest: String?
        }

        var body: String?
        var assets: [Asset]
    }

    /// "sha256:ABC…" → "abc…". nil se não for um SHA-256.
    static func checksum(_ digest: String?) -> String? {
        guard let digest = digest?.lowercased(), digest.hasPrefix("sha256:") else { return nil }
        let code = String(digest.dropFirst(7))
        guard code.count == 64, code.allSatisfy(\.isHexDigit) else { return nil }
        return code
    }

    /// Escolhe o arquivo do app numa release do GitHub (resposta da API).
    /// - Parameters:
    ///   - appName: "PhotoEditor-Dev" ou "PhotoEditor".
    ///   - preferredVariants: em ordem de preferência ("sdk27", "sdk26").
    public static func release(fromGitHubJSON data: Data, appName: String, preferredVariants: [String] = ["sdk27", "sdk26"]) -> AppRelease? {
        guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else { return nil }
        let candidates = release.assets.compactMap { asset -> (GitHubRelease.Asset, Parsed)? in
            guard let parsed = parse(assetName: asset.name), parsed.appName == appName else { return nil }
            return (asset, parsed)
        }
        func rank(_ variant: String) -> Int { preferredVariants.firstIndex(of: variant) ?? preferredVariants.count }
        let best = candidates.min { lhs, rhs in
            // Build mais novo primeiro; no mesmo build, a variante preferida.
            if lhs.1.build != rhs.1.build { return lhs.1.build > rhs.1.build }
            return rank(lhs.1.variant) < rank(rhs.1.variant)
        }
        guard let (asset, parsed) = best else { return nil }
        return AppRelease(
            version: parsed.version,
            build: parsed.build,
            assetName: asset.name,
            downloadURL: asset.browser_download_url,
            size: asset.size,
            checksum: checksum(asset.digest),
            notes: ReleaseNote.read(release.body)
        )
    }
}
