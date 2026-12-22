import Foundation

/// Um arquivo do app que não abriu direito.
public struct DataProblem: Equatable, Sendable, Identifiable {
    /// O que era o arquivo, em português ("Exemplos do perfil Cultos").
    public var what: String
    /// Quantos itens foram aproveitados e quantos se perderam (nil = não se aplica).
    public var recovered: Int?
    public var lost: Int?
    /// O app usou uma cópia de segurança no lugar.
    public var restoredFrom: Date?
    /// Onde o arquivo original ficou guardado.
    public var keptAt: URL?

    public init(what: String, recovered: Int? = nil, lost: Int? = nil, restoredFrom: Date? = nil, keptAt: URL? = nil) {
        self.what = what
        self.recovered = recovered
        self.lost = lost
        self.restoredFrom = restoredFrom
        self.keptAt = keptAt
    }

    public var id: String { "\(what)|\(keptAt?.path ?? "")" }
}

/// Cuida para nada do que o app aprendeu se perder:
/// - um arquivo com defeito é separado (nunca apagado nem gravado por cima);
/// - cópias de segurança dos perfis, uma por dia;
/// - a versão do formato dos dados.
///
///     <dados>/
///       format.json                 versão do formato
///       Profiles/, Sessions/, …
///       Backups/<data>/Profiles/    cópias dos perfis
///       Damaged/<data> <arquivo>    arquivos com defeito
public final class DataSafety: @unchecked Sendable {
    /// Versão do formato dos dados em disco. 1 = até a 0.10; 2 = eventos em pedaços (0.11).
    public static let currentFormat = 2

    public let root: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var found: [DataProblem] = []

    public init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    public var backupsFolder: URL { root.appendingPathComponent("Backups", isDirectory: true) }
    public var damagedFolder: URL { root.appendingPathComponent("Damaged", isDirectory: true) }
    var profilesFolder: URL { root.appendingPathComponent("Profiles", isDirectory: true) }

    // MARK: - Problemas

    /// Problemas encontrados desde a última vez (e esquece deles).
    public func takeProblems() -> [DataProblem] {
        lock.lock(); defer { lock.unlock() }
        let problems = found
        found = []
        return problems
    }

    public func report(_ problem: DataProblem) {
        lock.lock(); defer { lock.unlock() }
        if !found.contains(where: { $0.what == problem.what && $0.keptAt == problem.keptAt }) { found.append(problem) }
    }

    /// Separa um arquivo com defeito: ele sai do lugar (para nada ser gravado
    /// por cima dele) e fica guardado em "Damaged". Se não der para mover,
    /// tenta copiar.
    @discardableResult
    public func setAside(_ url: URL, now: Date = Date()) -> URL? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        try? fileManager.createDirectory(at: damagedFolder, withIntermediateDirectories: true)
        let name = "\(Self.stamp(now, time: true)) \(url.lastPathComponent)"
        var target = damagedFolder.appendingPathComponent(name)
        var counter = 2
        while fileManager.fileExists(atPath: target.path) {
            target = damagedFolder.appendingPathComponent("\(Self.stamp(now, time: true)) (\(counter)) \(url.lastPathComponent)")
            counter += 1
        }
        if (try? fileManager.moveItem(at: url, to: target)) != nil { return target }
        return (try? fileManager.copyItem(at: url, to: target)) != nil ? target : nil
    }

    // MARK: - Cópias de segurança

    public struct Backup: Equatable, Sendable, Identifiable {
        public var url: URL
        public var date: Date
        /// Feita antes de uma mudança grande (não é apagada sozinha).
        public var isKept: Bool
        public var id: String { url.path }
    }

    private static let dayNames = 10
    /// Arquivos soltos que também vão na cópia.
    private static let looseFiles = ["import-ledger.json"]

    /// Cópias dos perfis, da mais nova para a mais antiga.
    public func backups() -> [Backup] {
        guard let items = try? fileManager.contentsOfDirectory(at: backupsFolder, includingPropertiesForKeys: nil) else { return [] }
        return items.compactMap { url -> Backup? in
            let name = url.lastPathComponent
            guard fileManager.fileExists(atPath: url.appendingPathComponent("Profiles").path),
                  let date = Self.date(fromStamp: String(name.prefix(Self.dayNames))) else { return nil }
            return Backup(url: url, date: date, isKept: name.count > Self.dayNames)
        }.sorted { ($0.date, $0.url.lastPathComponent) > ($1.date, $1.url.lastPathComponent) }
    }

    /// Copia os perfis (com presets, exemplos e revisões). No disco do Mac a
    /// cópia é um clone: só ocupa espaço o que mudar depois.
    /// - Parameter reason: nome da cópia ("antes da 0.11"); nil = a cópia do dia.
    @discardableResult
    public func backUpProfiles(reason: String? = nil, now: Date = Date()) throws -> URL? {
        guard fileManager.fileExists(atPath: profilesFolder.path) else { return nil }
        let name = Self.stamp(now) + (reason.map { " \(EventNaming.sanitize($0))" } ?? "")
        let folder = backupsFolder.appendingPathComponent(name, isDirectory: true)
        if fileManager.fileExists(atPath: folder.appendingPathComponent("Profiles").path) { return folder }
        // Copia para um nome provisório: uma cópia pela metade nunca vale.
        let partial = backupsFolder.appendingPathComponent(".\(name).partial", isDirectory: true)
        try? fileManager.removeItem(at: partial)
        try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            try fileManager.copyItem(at: profilesFolder, to: partial.appendingPathComponent("Profiles", isDirectory: true))
            for name in Self.looseFiles {
                let file = root.appendingPathComponent(name)
                if fileManager.fileExists(atPath: file.path) { try fileManager.copyItem(at: file, to: partial.appendingPathComponent(name)) }
            }
            try? fileManager.removeItem(at: folder)
            try fileManager.moveItem(at: partial, to: folder)
        } catch {
            try? fileManager.removeItem(at: partial)
            throw error
        }
        return folder
    }

    /// A cópia do dia, se ainda não foi feita. Guarda as `keep` mais novas.
    @discardableResult
    public func dailyBackup(keep: Int = 7, now: Date = Date()) -> URL? {
        let made = try? backUpProfiles(now: now)
        let daily = backups().filter { !$0.isKept }
        for old in daily.dropFirst(max(1, keep)) { try? fileManager.removeItem(at: old.url) }
        return made ?? nil
    }

    /// O arquivo de um perfil na cópia mais nova que tem ele.
    public func latestBackup(of relativePath: String) -> (data: Data, date: Date)? {
        latestBackup(ofFile: "Profiles/\(relativePath)")
    }

    func latestBackup(ofFile path: String) -> (data: Data, date: Date)? {
        for backup in backups() {
            if let data = try? Data(contentsOf: backup.url.appendingPathComponent(path)) { return (data, backup.date) }
        }
        return nil
    }

    // MARK: - Exportar e restaurar

    /// Copia tudo o que o app aprendeu (perfis, presets, exemplos e revisões)
    /// para uma pasta escolhida por você.
    public func export(to folder: URL) throws {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("Profiles", isDirectory: true)
        if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
        try fileManager.copyItem(at: profilesFolder, to: target)
        for name in Self.looseFiles {
            let file = root.appendingPathComponent(name), copy = folder.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: file.path) else { continue }
            if fileManager.fileExists(atPath: copy.path) { try fileManager.removeItem(at: copy) }
            try fileManager.copyItem(at: file, to: copy)
        }
    }

    /// Perfis que há numa cópia (automática ou exportada). Vazio = não é uma cópia do app.
    public func profiles(in backup: URL) -> [Profile] {
        ProfileStore(root: backup.appendingPathComponent("Profiles"), fileManager: fileManager).loadAll()
    }

    /// Traz de volta os perfis de uma cópia. Os de agora com o mesmo id são
    /// trocados (antes, vão para uma cópia de segurança); os outros ficam.
    /// Devolve os perfis trazidos.
    @discardableResult
    public func restoreProfiles(from backup: URL, now: Date = Date()) throws -> [Profile] {
        let found = profiles(in: backup)
        guard !found.isEmpty else { return [] }
        try backUpProfiles(reason: "antes de restaurar \(Self.stamp(now, time: true).dropFirst(Self.dayNames + 1))", now: now)
        for profile in found {
            let source = backup.appendingPathComponent("Profiles").appendingPathComponent(profile.id.uuidString)
            let target = profilesFolder.appendingPathComponent(profile.id.uuidString)
            let partial = profilesFolder.appendingPathComponent(".\(profile.id.uuidString).partial")
            try fileManager.createDirectory(at: profilesFolder, withIntermediateDirectories: true)
            try? fileManager.removeItem(at: partial)
            try fileManager.copyItem(at: source, to: partial)
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            try fileManager.moveItem(at: partial, to: target)
        }
        return found
    }

    // MARK: - Versão do formato

    private struct Format: Codable {
        var version: Int
        var app: String?
    }

    private var formatURL: URL { root.appendingPathComponent("format.json") }

    /// Versão do formato dos dados que estão no disco (nil = pasta nova).
    public func storedFormat() -> Int? {
        if let data = try? Data(contentsOf: formatURL), let format = try? JSONDecoder().decode(Format.self, from: data) { return format.version }
        let hasData = fileManager.fileExists(atPath: profilesFolder.path) || fileManager.fileExists(atPath: root.appendingPathComponent("Sessions").path)
        return hasData ? 1 : nil
    }

    /// Os dados são de uma versão mais nova do app (que este não conhece)?
    public var isFromNewerVersion: Bool { (storedFormat() ?? 0) > Self.currentFormat }

    public func recordFormat(app: String) throws {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(Format(version: Self.currentFormat, app: app)).write(to: formatURL, options: .atomic)
    }

    // MARK: - Datas nos nomes

    static func stamp(_ date: Date, time: Bool = false, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day = String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return time ? day + String(format: " %02ldh%02ldm%02ld", c.hour ?? 0, c.minute ?? 0, c.second ?? 0) : day
    }

    static func date(fromStamp text: String, calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 2000 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
