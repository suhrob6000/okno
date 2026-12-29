import Foundation

/// Windows как отдельный компьютер в сети Mac. vmnet открывает маленькая программа okno-net:
/// macOS спрашивает пароль администратора, Okno его не видит.
public enum Bridge {
    public static var helper: String? {
        let path = Bundle.main.resourceURL?.appendingPathComponent("Engine/okno-net").path
        return path.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
    }

    /// Интерфейс, через который Mac выходит в сеть.
    public static func interface() -> String? {
        guard let text = try? String(decoding: Shell.run("/sbin/route", ["-n", "get", "default"]), as: UTF8.self) else { return nil }
        let name = text.split(separator: "\n").first { $0.contains("interface:") }?.split(separator: ":").last?.trimmingCharacters(in: .whitespaces)
        return name.flatMap { $0.hasPrefix("en") ? $0 : nil }   // через VPN и модемы мост не строится
    }

    public static func open(socket: String) throws {
        guard let helper else { throw OknoError("В этой сборке нет модуля сети") }
        guard let interface = interface() else { throw OknoError("Mac не подключён к сети по Wi-Fi или кабелю") }
        try? FileManager.default.removeItem(atPath: socket)
        let log = socket + ".log"
        try? FileManager.default.removeItem(atPath: log)
        let script = """
        on run argv
        set c to ""
        repeat with i from 1 to 5
        set c to c & quoted form of (item i of argv) & " "
        end repeat
        do shell script c & "> /dev/null 2>&1 &" with prompt (item 6 of argv) with administrator privileges
        end run
        """
        try Shell.run("/usr/bin/osascript", ["-e", script, helper, interface, socket, "\(getuid())", "\(getgid())",
                                               String(localized: "Okno подключает Windows к вашей сети как отдельный компьютер.")])
        for _ in 0..<50 {
            if FileManager.default.fileExists(atPath: socket) { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw OknoError("Не удалось подключиться к сети \(interface)")
    }

    /// Постоянный адрес сетевой карты: роутер и кассы узнают эту Windows после перезапуска.
    static func mac(_ id: UUID) -> String {
        let b = id.uuid
        return String(format: "52:54:00:%02x:%02x:%02x", b.0, b.1, b.2)
    }
}
