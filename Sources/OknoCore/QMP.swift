import Foundation

/// Минимальный клиент QMP: отдельное соединение на каждую команду.
public enum QMP {
    @discardableResult
    public static func execute(_ command: String, _ arguments: [String: Any]? = nil,
                               socket path: String) throws -> Any? {
        // QEMU говорит с одним собеседником сразу и отказывает, пока не закрыл прошлое соединение.
        var attempts = 20
        var connected = try? UnixSocket.connect(path)
        while connected == nil, attempts > 0, FileManager.default.fileExists(atPath: path) {
            Thread.sleep(forTimeInterval: 0.1)
            attempts -= 1
            connected = try? UnixSocket.connect(path)
        }
        let fd = try connected ?? UnixSocket.connect(path)
        defer { close(fd) }
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var buffer = Data()
        func readObject() throws -> [String: Any] {
            while true {
                if let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[buffer.startIndex..<end])
                    buffer = Data(buffer[(end + 1)...])
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { return object }
                    continue
                }
                var chunk = [UInt8](repeating: 0, count: 4096)
                let n = read(fd, &chunk, chunk.count)
                guard n > 0 else { throw OknoError("Виртуальная машина не ответила") }
                buffer.append(contentsOf: chunk[0..<n])
            }
        }
        func send(_ name: String, _ args: [String: Any]?) throws -> Any? {
            var message: [String: Any] = ["execute": name]
            if let args { message["arguments"] = args }
            let data = try JSONSerialization.data(withJSONObject: message) + Data([10])
            guard data.withUnsafeBytes({ write(fd, $0.baseAddress, data.count) }) == data.count else {
                throw OknoError("Не удалось отправить команду")
            }
            while true {   // пропускаем асинхронные события
                let reply = try readObject()
                if let result = reply["return"] { return result }
                if let error = reply["error"] as? [String: Any] {
                    throw OknoError(error["desc"] as? String ?? String(localized: "Ошибка QMP"))
                }
            }
        }
        _ = try readObject()   // приветствие
        _ = try send("qmp_capabilities", nil)
        return try send(command, arguments)
    }

    /// Сколько байт гость прочитал с диска.
    public static func bytesRead(_ device: String, socket: String) throws -> Int {
        let all = try execute("query-blockstats", socket: socket) as? [[String: Any]] ?? []
        let stats = all.first { $0["device"] as? String == device }?["stats"] as? [String: Any]
        return (stats?["rd_bytes"] as? NSNumber)?.intValue ?? 0
    }
}
