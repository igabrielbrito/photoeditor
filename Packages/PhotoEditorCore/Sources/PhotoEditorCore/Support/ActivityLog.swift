import Foundation

/// Registro do que o app fez, para descobrir a causa quando algo trava ou dá
/// errado. Fica só neste Mac, e nunca leva nomes de fotos, de eventos nem de
/// pessoas.
public final class ActivityLog: @unchecked Sendable {
    public let folder: URL
    private let maximumBytes: Int
    private let maximumFiles: Int
    private let queue = DispatchQueue(label: "PhotoEditor.registro", qos: .utility)
    private var handle: FileHandle?
    private var size = 0

    public init(folder: URL, maximumBytes: Int = 1_000_000, maximumFiles: Int = 4) {
        self.folder = folder
        self.maximumBytes = maximumBytes
        self.maximumFiles = maximumFiles
    }

    /// Nome curto de um evento no registro ("evento 3F2A").
    public static func label(_ id: UUID) -> String { "evento \(id.uuidString.prefix(4))" }

    public func write(_ message: String, at date: Date = Date()) {
        queue.async { self.append(message, at: date) }
    }

    /// Arquivos do registro, do mais novo ao mais antigo.
    public var files: [URL] {
        queue.sync { (0..<maximumFiles).map(file(_:)).filter { FileManager.default.fileExists(atPath: $0.path) } }
    }

    /// Espera o que falta gravar.
    public func flush() { queue.sync {} }

    private func file(_ index: Int) -> URL {
        folder.appendingPathComponent(index == 0 ? "registro.log" : "registro.\(index).log")
    }

    private func append(_ message: String, at date: Date) {
        let line = "\(Self.formatter.string(from: date))  \(message.replacingOccurrences(of: "\n", with: " "))\n"
        let data = Data(line.utf8)
        if handle == nil { open() }
        if size + data.count > maximumBytes { rotate() }
        guard let handle else { return }
        guard (try? handle.write(contentsOf: data)) != nil else {
            // Disco cheio, ou a pasta foi apagada: tenta abrir de novo na próxima.
            self.handle = nil
            return
        }
        size += data.count
    }

    private func open() {
        let fileManager = FileManager.default, url = file(0)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path) { _ = fileManager.createFile(atPath: url.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: url)
        size = Int((try? handle?.seekToEnd()) ?? 0)
    }

    private func rotate() {
        let fileManager = FileManager.default
        try? handle?.close()
        handle = nil
        try? fileManager.removeItem(at: file(maximumFiles - 1))
        for index in stride(from: maximumFiles - 2, through: 0, by: -1) where fileManager.fileExists(atPath: file(index).path) {
            try? fileManager.moveItem(at: file(index), to: file(index + 1))
        }
        open()
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()
}
