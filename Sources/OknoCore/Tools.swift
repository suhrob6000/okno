import Foundation

/// Программы командной строки, которые идут вместе с Okno: smbd, pdbedit, wimlib-imagex.
public enum Tools {
    /// Полный путь, если программа есть. OKNO_TOOLS — своя папка для проверок.
    public static func path(_ name: String) -> String? {
        let own = ProcessInfo.processInfo.environment["OKNO_TOOLS"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.resourceURL?.appendingPathComponent("Engine/tools")
        // Запасной путь — Homebrew: там smbd называется иначе, чтобы не путать с системным.
        let brew = ["smbd": "/opt/homebrew/sbin/samba-dot-org-smbd"][name] ?? "/opt/homebrew/bin/\(name)"
        return [own?.appendingPathComponent("bin/\(name)").path, brew].compactMap { $0 }
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }
}
