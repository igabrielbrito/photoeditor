import Foundation

/// Uma versão do app publicada no GitHub.
public struct AppRelease: Equatable, Sendable {
    public var version: String
    public var build: Int
    public var assetName: String
    /// Link público do arquivo (funciona sem login só em repositório público).
    public var downloadURL: URL
    /// Endereço do arquivo na API do GitHub (baixa com token, em repositório privado).
    public var apiURL: URL?
    public var size: Int?
    public var title: String?

    public init(version: String, build: Int, assetName: String, downloadURL: URL, apiURL: URL? = nil, size: Int? = nil, title: String? = nil) {
        self.version = version
        self.build = build
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.apiURL = apiURL
        self.size = size
        self.title = title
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
            var url: URL?
            var size: Int?
        }

        var name: String?
        var assets: [Asset]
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
        return AppRelease(version: parsed.version, build: parsed.build, assetName: asset.name, downloadURL: asset.browser_download_url, apiURL: asset.url, size: asset.size, title: release.name)
    }
}
