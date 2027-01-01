import Foundation

/// O que o macOS lê dentro de uma foto exportada.
public struct ExportReading: Sendable {
    public var width: Int
    public var height: Int
    /// "2026:12:20 19:30:05", como está no EXIF.
    public var taken: String?
    public var fraction: String?
    public var camera: String?
    public var serial: String?
    public var look: PhotoLook?
    /// O XMP, quando o macOS sabe achá-lo (nos formatos em que ele fica no fim do arquivo).
    public var xmp: String?

    public init(width: Int, height: Int, taken: String? = nil, fraction: String? = nil, camera: String? = nil, serial: String? = nil, look: PhotoLook? = nil, xmp: String? = nil) {
        self.width = width
        self.height = height
        self.taken = taken
        self.fraction = fraction
        self.camera = camera
        self.serial = serial
        self.look = look
        self.xmp = xmp
    }
}

/// Um arquivo na pasta de exportação.
public struct ExportFile: Equatable, Sendable {
    /// O caminho dentro da pasta.
    public var path: String
    public var bytes: Int64
    public var createdAt: Date
    public var modifiedAt: Date

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey]

    /// nil = não é um arquivo (ou não existe mais).
    public init?(_ url: URL, path: String) {
        // Um endereço novo: o outro pode ter guardado os dados de antes.
        guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: Self.keys),
              values.isRegularFile == true, values.isSymbolicLink != true, let bytes = values.fileSize else { return nil }
        self.path = path
        self.bytes = Int64(bytes)
        modifiedAt = values.contentModificationDate ?? .distantPast
        createdAt = values.creationDate ?? modifiedAt
    }

    /// As fotos prontas desta pasta e das pastas dentro dela (nil = a pasta não
    /// existe, ou o macOS não deixa ler). O JPEG que a câmera fez junto com um
    /// RAW não é uma exportação.
    public static func list(_ folder: URL) -> [ExportFile]? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue,
              (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil,
              let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        var photos: [ExportFile] = [], raws: Set<String> = []
        func base(_ path: String) -> String { (path as NSString).deletingPathExtension.lowercased() }
        while let url = all.nextObject() as? URL {
            let type = url.pathExtension.lowercased(), path = url.pathComponents.suffix(all.level).joined(separator: "/")
            if ImportSettings.rawExtensions.contains(type) {
                raws.insert(base(path))
            } else if ExportedPhoto.extensions.contains(type), let file = ExportFile(url, path: path) {
                photos.append(file)
            }
        }
        return photos.filter { !raws.contains(base($0.path)) }.sorted { $0.path < $1.path }
    }
}

public extension ExportedPhoto {
    init(_ file: ExportFile, in folder: URL, reading: ExportReading) {
        self.init(path: file.path, bytes: file.bytes, createdAt: file.createdAt, modifiedAt: file.modifiedAt, width: reading.width, height: reading.height,
                  taken: reading.taken, fraction: reading.fraction, camera: reading.camera, serial: reading.serial, look: reading.look)
        if let xmp = Self.xmp(at: folder.file(file.path)) ?? reading.xmp { read(xmp: xmp) }
    }

    /// O arquivo ainda é o que o app leu?
    func isSame(as file: ExportFile) -> Bool { file.bytes == bytes && file.modifiedAt == modifiedAt }

    private static func xmp(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 1 << 20)).flatMap { xmp(in: $0) }
    }

    var takenAt: Date? {
        guard let taken else { return nil }
        let numbers = [0, 4, 6, 8, 10, 12].map { start in Int(taken.dropFirst(start).prefix(start == 0 ? 4 : 2)) }
        return Calendar.current.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4], second: numbers[5]))
    }
}
