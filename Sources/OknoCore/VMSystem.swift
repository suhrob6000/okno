import CryptoKit
import Foundation

/// Система внутри машины. У Windows есть агент Okno, остальным хватает стандартных драйверов Linux.
public enum GuestSystem: String, Codable, CaseIterable, Sendable {
    case windows, ubuntu, debian, other
    public var name: String {
        switch self {
        case .windows: "Windows 11"
        case .ubuntu: "Ubuntu"
        case .debian: "Debian"
        case .other: String(localized: "Другая система")
        }
    }
    public var isWindows: Bool { self == .windows }
    public var minimumDisk: Int { isWindows ? 64 : 24 }
}

/// Диск OKNO для Linux: сценарий, который подключает папки Mac и общий буфер обмена.
public enum LinuxTools {
    static func version() throws -> String {
        guard let guest = AnswerFile.guestFolder else { throw OknoError("В приложении нет файлов для Linux") }
        return SHA256.hash(data: try Data(contentsOf: guest.appendingPathComponent("setup.sh"))).prefix(8).map { String(format: "%02x", $0) }.joined() + "\n"
    }
    /// QEMU не запустится, если хоть одну папку нельзя открыть: её удалили, диск отключён или macOS не дала доступ.
    public static func unavailable(_ folders: [SharedFolder]) -> [SharedFolder] {
        folders.filter {
            guard let dir = opendir($0.path) else { return true }
            closedir(dir)
            return false
        }
    }

    /// Установщик системы в самом конце записывает в память прошивки свой загрузчик: \EFI\debian\shimaa64.efi.
    /// Пока его нет, установка не закончена, сколько бы места ни занимал диск.
    public static func isInstalled(vars: URL) -> Bool {
        guard let data = try? Data(contentsOf: vars, options: .mappedIfSafe) else { return false }
        func wide(_ s: String) -> Data { s.data(using: .utf16LittleEndian)! }
        var from = data.startIndex
        while let start = data.range(of: wide("\\EFI\\"), in: from..<data.endIndex) {
            var name = "", at = start.upperBound
            while at + 1 < data.endIndex, name.count < 128, data[at + 1] == 0, (32..<127).contains(data[at]) {
                name.append(Character(UnicodeScalar(data[at])))
                at += 2
            }
            name = name.lowercased()
            if name.hasSuffix("aa64.efi"), !name.hasPrefix("boot\\") { return true }
            from = start.upperBound
        }
        return false
    }

    /// Часы Linux стоят, пока машина на паузе или Mac спит. Без qemu-guest-agent внутри ничего не меняется.
    public static func syncClock(socket: String) {
        guard let fd = try? UnixSocket.connect(socket) else { return }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        func ask(_ text: String) -> [String: Any]? {
            let data = Data((text + "\n").utf8)
            guard data.withUnsafeBytes({ write(fd, $0.baseAddress, data.count) }) == data.count else { return nil }
            var line = Data(), byte: UInt8 = 0
            while read(fd, &byte, 1) == 1, line.count < 4096 { if byte == 10 { break }; if byte != 0xff { line.append(byte) } }
            return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        }
        // Метка отличает наш ответ от запоздавших чужих.
        let id = Int.random(in: 1..<1 << 30)
        guard var reply = ask(#"{"execute":"guest-sync","arguments":{"id":\#(id)}}"#) else { return }
        for _ in 0..<8 where (reply["return"] as? NSNumber)?.intValue != id { guard let next = ask("") else { return }; reply = next }
        guard let time = (ask(#"{"execute":"guest-get-time"}"#)?["return"] as? NSNumber)?.doubleValue,
              abs(time / 1e9 - Date().timeIntervalSince1970) > 1.5 else { return }
        _ = ask(#"{"execute":"guest-set-time","arguments":{"time":\#(Int(Date().timeIntervalSince1970 * 1e9))}}"#)
    }

    public static func insert(_ iso: URL, socket: String) throws {
        let file = QEMU.escape(iso.path).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        try QMP.execute("human-monitor-command", ["command-line": "drive_add 0 \"if=none,id=cdtools,media=cdrom,format=raw,readonly=on,file=\(file)\""], socket: socket)
        try QMP.execute("device_add", ["driver": "usb-storage", "bus": "usb.0", "drive": "cdtools", "id": "cdtools-usb"], socket: socket)
    }

    /// Метка 9p и имя папки построчно: сценарий читает их при каждом запуске.
    static func list(_ folders: [SharedFolder]) -> String {
        tagged(folders).map { "\($0.tag)\t\($0.folder.readOnly ? "ro" : "rw")\t\($0.folder.name)\n" }.joined()
    }
    static func tagged(_ folders: [SharedFolder]) -> [(tag: String, folder: SharedFolder)] {
        SharedFolderServer.unique(folders).filter { !$0.path.contains("\n") }.enumerated().map { ("okno\($0.offset)", $0.element) }
    }

    static func build(at url: URL, folders: [SharedFolder]) throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        guard let guest = AnswerFile.guestFolder else { throw OknoError("В приложении нет файлов для Linux") }
        try fm.copyItem(at: guest.appendingPathComponent("setup.sh"), to: dir.appendingPathComponent("setup.sh"))
        try list(folders).write(to: dir.appendingPathComponent("folders"), atomically: true, encoding: .utf8)
        try Shell.run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-iso", "-joliet", "-default-volume-name", "OKNO", "-o", url.path, dir.path])
    }
}
