import Foundation

public enum FileCopyError: Error, Equatable, CustomStringConvertible {
    case destinationExists(String)
    case verificationFailed(String)
    case cannotOpen(String)

    public var description: String {
        switch self {
        case let .destinationExists(name): return "Já existe um arquivo \(name) no destino"
        case let .verificationFailed(name): return "A cópia de \(name) não ficou idêntica ao original"
        case let .cannotOpen(name): return "Não foi possível abrir \(name)"
        }
    }
}

/// Cópia com verificação: lê o original uma única vez, grava num arquivo
/// temporário, relê a cópia e só dá o nome final se as duas forem idênticas.
/// Nunca altera nem apaga nada na origem.
public enum FileCopier {
    public static let chunkSize = 4 * 1024 * 1024

    @discardableResult
    public static func copyVerified(from source: URL, to destination: URL, fileManager: FileManager = .default) throws -> UInt64 {
        if fileManager.fileExists(atPath: destination.path) {
            throw FileCopyError.destinationExists(destination.lastPathComponent)
        }
        let partial = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).partial")
        try? fileManager.removeItem(at: partial)
        guard fileManager.createFile(atPath: partial.path, contents: nil) else {
            throw FileCopyError.cannotOpen(partial.lastPathComponent)
        }

        var sourceHash: UInt64 = 0
        do {
            guard let input = FileHandle(forReadingAtPath: source.path) else { throw FileCopyError.cannotOpen(source.lastPathComponent) }
            guard let output = FileHandle(forWritingAtPath: partial.path) else { throw FileCopyError.cannotOpen(partial.lastPathComponent) }
            defer {
                try? input.close()
                try? output.close()
            }
            var hasher = StreamingHash()
            while true {
                let chunk = try input.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(chunk)
                try output.write(contentsOf: chunk)
            }
            try output.synchronize()
            sourceHash = hasher.value
        } catch {
            try? fileManager.removeItem(at: partial)
            throw error
        }

        let copyHash = try hashFile(partial)
        guard copyHash == sourceHash else {
            try? fileManager.removeItem(at: partial)
            throw FileCopyError.verificationFailed(source.lastPathComponent)
        }

        // Mantém a data original (o Lightroom e o app usam para ordenar).
        if let attributes = try? fileManager.attributesOfItem(atPath: source.path),
           let date = attributes[.modificationDate] as? Date {
            try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: partial.path)
        }
        try fileManager.moveItem(at: partial, to: destination)
        return sourceHash
    }

    public static func hashFile(_ url: URL) throws -> UInt64 {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { throw FileCopyError.cannotOpen(url.lastPathComponent) }
        defer { try? handle.close() }
        var hasher = StreamingHash()
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(chunk)
        }
        return hasher.value
    }
}

/// FNV-1a 64 bits incremental (rápido, sem dependências).
public struct StreamingHash {
    public private(set) var value: UInt64 = 0xcbf29ce484222325

    public init() {}

    public mutating func update(_ data: Data) {
        var hash = value
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                hash ^= UInt64(byte)
                hash = hash &* 0x100000001b3
            }
        }
        value = hash
    }
}
