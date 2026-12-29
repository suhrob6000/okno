import CryptoKit
import Foundation

/// Группы документов, для которых выбирают, чем их открывать.
public enum DocumentKind: String, CaseIterable, Sendable {
    case tables, texts, slides, pdf, images, links
    /// Расширения, а для ссылок — схемы адресов.
    public var types: [String] {
        switch self {
        case .tables: return ["xlsx", "xls", "xlsm", "csv", "ods", "numbers"]
        case .texts: return ["docx", "doc", "odt", "rtf", "pages"]
        case .slides: return ["pptx", "ppt", "odp", "key"]
        case .pdf: return ["pdf"]
        case .images: return ["png", "jpg", "jpeg", "gif", "tiff", "heic"]
        case .links: return ["http", "https"]
        }
    }
    public static func of(_ type: String) -> DocumentKind? { allCases.first { $0.types.contains(type.lowercased()) } }
}

public enum Opener: Hashable, Sendable {
    /// На Mac, если в Windows для этого нет программы.
    case auto
    case windows, mac
    /// Программа Mac по пути к ней.
    case app(String)
    init(_ text: String) {
        switch text { case "auto": self = .auto; case "windows": self = .windows; case "mac": self = .mac; default: self = .app(text) }
    }
    var text: String {
        switch self { case .auto: return "auto"; case .windows: return "windows"; case .mac: return "mac"; case .app(let path): return path }
    }
}

extension VMConfig {
    public subscript(opener kind: DocumentKind) -> Opener {
        get {
            if let text = openers?[kind.rawValue] { return Opener(text) }
            switch kind { case .tables, .texts, .slides: return .auto; case .pdf, .images, .links: return .windows }
        }
        set { openers = (openers ?? [:]).merging([kind.rawValue: newValue.text]) { $1 } }
    }
    /// Сообщение агенту: какие типы файлов направить на Mac.
    public var handlers: [String: Any] {
        var lists = ["auto": [String](), "mac": [], "windows": []]
        for kind in DocumentKind.allCases {
            let place: String
            switch self[opener: kind] { case .auto: place = "auto"; case .windows: place = "windows"; case .mac, .app: place = "mac" }
            lists[place]! += kind.types
        }
        return lists.reduce(into: ["t": "handlers"]) { $0[$1.key] = $1.value }
    }
    /// Адрес, который Windows просит открыть на Mac. Только http и https и только если это разрешено.
    public func link(_ text: String) -> URL? {
        guard self[opener: .links] != .windows, self[opener: .links] != .auto, text.utf8.count <= 8192,
              let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else { return nil }
        return url
    }
}

/// Следит, когда программа Mac сохранит документ. Смотрит на путь, а не на открытый файл:
/// Excel и другие программы при сохранении подменяют файл новым.
public struct SaveWatch: Sendable {
    struct Stamp: Equatable, Sendable {
        let size: Int64, inode: UInt64, seconds, nanoseconds: Int
        init?(_ file: URL) {
            var s = stat()
            guard lstat(file.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
            size = s.st_size; inode = s.st_ino; seconds = s.st_mtimespec.tv_sec; nanoseconds = s.st_mtimespec.tv_nsec
        }
    }
    public let file: URL
    private var known: Stamp?, seen: Stamp?, quiet = 0
    public init(_ file: URL) { self.file = file; known = Stamp(file) }

    /// Вызывается раз в секунду. true — документ сохранён и больше не меняется.
    public mutating func poll() -> Bool {
        // Нет файла — программа как раз его подменяет.
        guard let now = Stamp(file), now != known else { seen = nil; return false }
        guard now == seen else { seen = now; quiet = 0; return false }
        quiet += 1
        return quiet >= (now.size == 0 ? 5 : 1)   // пустой файл обычно ещё не дописан
    }
    public var hasChanges: Bool { Stamp(file) != known && Stamp(file) != nil }
    /// Нынешняя версия передана.
    public mutating func accept() { known = seen ?? known; seen = nil }
}

/// Версия документа, готовая к отправке в Windows.
public struct SavedVersion: Sendable {
    public let drop: String, sum: String
    let folder: URL
    public static let limit = 500 << 20

    /// Клон в папке обмена. Имя папки случайное, файл внутри всегда называется data: имён и путей Mac в Windows не посылаем.
    public init(_ file: URL, exchange: URL) throws {
        let fm = FileManager.default
        drop = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        folder = exchange.appendingPathComponent(drop)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let copy = folder.appendingPathComponent("data")
            try fm.copyItem(at: file, to: copy)
            let info = try fm.attributesOfItem(atPath: copy.path)
            guard info[.type] as? FileAttributeType == .typeRegular, (info[.size] as? Int ?? .max) <= Self.limit else {
                throw OknoError("Файлы больше 500 МБ в Windows не возвращаются.")
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            sum = try Self.sum(copy)
        } catch { try? fm.removeItem(at: folder); throw error }
    }
    public func remove() { try? FileManager.default.removeItem(at: folder) }

    public static func sum(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
