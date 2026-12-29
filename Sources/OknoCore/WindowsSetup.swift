import Foundation

/// Редакции из официального образа Windows 11.
public enum WindowsEdition: String, Codable, CaseIterable, Sendable {
    case home, pro
    /// Имя в образе одинаковое для всех языков.
    var image: String { self == .home ? "Windows 11 Home" : "Windows 11 Pro" }
    public var name: String { self == .home ? String(localized: "Домашняя") : "Pro" }
}

/// Пароль новой учётной записи: только на время установки, отдельным файлом с доступом владельца.
public enum SetupPassword {
    public static func valid(_ text: String) -> Bool {
        text.count <= 127 && text == text.trimmingCharacters(in: .whitespaces) && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
    static func file(_ paths: VMPaths) -> URL { paths.folder.appendingPathComponent("setup.secret") }
    public static func save(_ password: String, paths: VMPaths) throws {
        guard !password.isEmpty else { return }
        try FileManager.default.createDirectory(at: paths.folder, withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: file(paths).path, contents: Data(password.utf8), attributes: [.posixPermissions: 0o600]) else { throw OknoError("Не удалось сохранить пароль для установки") }
    }
    public static func read(_ paths: VMPaths) -> String? { try? String(contentsOf: file(paths), encoding: .utf8) }
    public static func exists(_ paths: VMPaths) -> Bool { FileManager.default.fileExists(atPath: file(paths).path) }
    public static func remove(_ paths: VMPaths) { try? FileManager.default.removeItem(at: file(paths)) }
}
