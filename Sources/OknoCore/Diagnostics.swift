import Foundation

/// Убирает из журналов всё личное. Лучше вырезать лишнее, чем показать чужое имя или документ.
public struct Redactor: Sendable {
    private let known: [String], bundle: String
    /// secrets — имена людей, машин, папок и программ этого Mac.
    public init(secrets: [String], home: String = NSHomeDirectory(), bundle: String = Bundle.main.bundlePath) {
        self.bundle = bundle
        known = Set((secrets + [home, (home as NSString).lastPathComponent]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 2 })
            .sorted { $0.count > $1.count }
    }

    private static let rules: [(NSRegularExpression, String)] = [
        // Последние два правила — имена документов без пути. В путях бывают пробелы, поэтому вырезаем до конца строки или закрывающей кавычки.
        (#"(?:file://)?/(?:Users|Volumes|private|tmp|var|home|media|opt|Library|Applications|Network)/[^"'»<>|\n]*"#, "<path>"),
        (#"~/[^"'»<>|\n]*"#, "<path>"),
        (#"\\\\[^\s\\"'][^"'»<>|\n]*"#, "<path>"),
        (#"\b[A-Za-z]:[\\/][^"'»<>|\n]*"#, "<path>"),
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>"),
        (#"(?i)\b[A-Z0-9]{5}(?:-[A-Z0-9]{5}){4}\b"#, "<key>"),
        (#"(?i)((?:password|passwd|пароль|token|secret|key|ключ)["']?\s*[:=]\s*)(?:"[^"\n]*"|'[^'\n]*'|[^\s,;]+)"#, "$1<hidden>"),
        (#"(?i)\b[0-9A-F]{2}(?:[:-][0-9A-F]{2}){5}\b"#, "<address>"),
        (#"\b\d{1,3}(?:\.\d{1,3}){3}\b"#, "<address>"),
        (#"(?i)\b(?:[0-9a-f]{1,4}:){3,7}[0-9a-f]{1,4}\b"#, "<address>"),
        (#"(?i)\b[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}(?:[0-9A-F-]*)\b"#, "<id>"),
        (#"\b[A-Za-z0-9+/_-]{28,}={0,2}"#, "<hidden>"),
        (#"[^\s"'«»/\\:]+\.(?i:xlsx?|xlsm|csv|docx?|pptx?|pdf|rtf|txt|odt|ods|png|jpe?g|heic|zip|1cd|dt|epf|exe|msi|lnk|iso|qcow2)\b"#, "<file>"),
        (#"«[^»\n]*»"#, "«…»"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    public func clean(_ text: String) -> String {
        var out = text.precomposedStringWithCanonicalMapping   // «й» из имён файлов macOS бывает из двух знаков
        if bundle.count > 1 { out = out.replacingOccurrences(of: bundle, with: "<Okno>") }
        for (rule, new) in Self.rules { out = rule.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: new) }
        for word in known {
            // Короткое имя («Run», «Дом») ищем целым словом, иначе пострадают обычные слова.
            let plain = NSRegularExpression.escapedPattern(for: word.precomposedStringWithCanonicalMapping)
            let pattern = word.count < 5 ? #"(?<![\p{L}\p{N}])"# + plain + #"(?![\p{L}\p{N}])"# : plain
            out = out.replacingOccurrences(of: "(?i)" + pattern, with: "<name>", options: .regularExpression)
        }
        return out
    }
}

public enum Diagnostics {
    /// Настройки машины по белому списку: имя, папки, программы, ключ и учётная запись не попадают никогда.
    public static func summary(_ vm: VMConfig, number: Int, state: String) -> String {
        let rows: [(String, Any)] = [
            ("system", vm.system.rawValue), ("state", state), ("installing", vm.installing), ("downloading", vm.download != nil),
            ("profile", vm.profile.rawValue), ("cpus", vm.cpus), ("memoryGB", vm.memoryGB), ("diskGB", vm.diskGB),
            ("display", vm.display.rawValue), ("3D", vm.accelerated), ("vulkan", vm.vulkan), ("mode", vm.mode.rawValue), ("retina", vm.retina),
            ("screen", vm.screenSize.map { "\($0.width)x\($0.height)" } ?? "auto"), ("scale", vm.screenScale ?? 0), ("coherenceScale", vm.coherenceScale ?? 0),
            ("sound", vm.sound), ("microphone", vm.microphone), ("clipboard", vm.clipboard), ("notifications", vm.notifications),
            ("ownAddress", vm.bridged), ("forwards", vm.forwards.count), ("folders", vm.shares.count), ("readOnlyFolders", vm.shares.filter(\.readOnly).count),
            ("pauseAfter", vm.pauseAfter), ("dailySnapshots", vm.dailySnapshots), ("backupDays", vm.backup?.days ?? -1), ("onClose", vm.onClose.rawValue), ("macApps", vm.pinned.count),
            ("ownDrivers", vm.driversISO != nil), ("edition", vm.edition?.rawValue ?? "")]
        return "[machine \(number)]\n" + rows.map { "\($0.0) = \($0.1)" }.joined(separator: "\n") + "\n"
    }

    /// Слова, которых в отчёте быть не должно.
    public static func secrets(_ vms: [VMConfig]) -> [String] {
        var words = [NSUserName(), NSFullUserName(), ProcessInfo.processInfo.hostName, Foundation.Host.current().localizedName ?? ""]
        words += NSFullUserName().split(separator: " ").map(String.init).filter { $0.count > 2 }
        for vm in vms {
            words += [vm.name, vm.token, vm.account ?? "", vm.id.uuidString, vm.windowsISO ?? "", vm.driversISO ?? ""]
            for folder in vm.shares { words += [folder.name, folder.path] }
            if let folder = vm.backup?.folder { words += [folder, (folder as NSString).lastPathComponent] }
            for app in vm.pinned + vm.recent + (vm.favorites ?? []) + (vm.startApps ?? []) { words += [app.name, app.path] }
        }
        let common = Set(GuestSystem.allCases.map(\.name))
        return words.filter { !common.contains($0) }
    }

    /// Файлы уже должны быть очищены.
    public static func zip(_ files: [String: String], to url: URL) throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), folder = dir.appendingPathComponent("Okno-report")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        for (name, text) in files { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try? fm.removeItem(at: url)
        try Shell.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", folder.path, url.path])
    }
}
