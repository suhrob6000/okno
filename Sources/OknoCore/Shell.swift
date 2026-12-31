import Foundation

public struct OknoError: LocalizedError {
    public let message: String
    /// Готовый текст, например ответ QEMU. Литералы выбирают второй вариант и переводятся.
    @_disfavoredOverload public init(_ message: String) { self.message = message }
    public init(_ message: String.LocalizationValue) { self.message = String(localized: message) }
    public var errorDescription: String? { message }
}

/// Подробности работы в stderr, когда задана переменная OKNO_DEBUG.
private let debugging = ProcessInfo.processInfo.environment["OKNO_DEBUG"] != nil
public func debugLog(_ text: @autoclosure () -> String) {
    if debugging { FileHandle.standardError.write(Data("\(Date().timeIntervalSince1970) \(text())\n".utf8)) }
}

public enum Shell {
    @discardableResult
    public static func run(_ tool: String, _ args: [String], input: String? = nil, stop: Stop? = nil, output: ((String) -> Void)? = nil) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        // Ошибки пишем в файл: второй непрочитанный pipe мог бы заблокировать процесс.
        let errURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errURL) }
        process.standardError = try FileHandle(forWritingTo: errURL)
        let stdin = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        try process.run()
        stop?.watch(process)
        defer { stop?.watch(nil) }
        if let input {
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        var data = Data()
        if let output {
            while case let part = pipe.fileHandleForReading.availableData, !part.isEmpty { output(String(decoding: part, as: UTF8.self)) }
        } else { data = pipe.fileHandleForReading.readDataToEndOfFile() }
        process.waitUntilExit()
        if stop?.stopped == true { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            throw OknoError("\((tool as NSString).lastPathComponent): \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return data
    }
}

/// Прерывает долгую работу: завершает программу, которая сейчас выполняется, и не даёт начать следующую.
public final class Stop: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var flag = false
    public init() {}
    public var stopped: Bool { lock.withLock { flag } }
    public func stop() { lock.withLock { flag = true; process?.terminate() } }
    func watch(_ new: Process?) { lock.withLock { process = new; if flag { new?.terminate() } } }
}
