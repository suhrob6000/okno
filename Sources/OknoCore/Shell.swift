import Foundation

public struct OknoError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Подробности работы в stderr, когда задана переменная OKNO_DEBUG.
private let debugging = ProcessInfo.processInfo.environment["OKNO_DEBUG"] != nil
public func debugLog(_ text: @autoclosure () -> String) {
    if debugging { FileHandle.standardError.write(Data("\(Date().timeIntervalSince1970) \(text())\n".utf8)) }
}

public enum Shell {
    @discardableResult
    public static func run(_ tool: String, _ args: [String], input: String? = nil) throws -> Data {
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
        if let input {
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let err = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            throw OknoError("\((tool as NSString).lastPathComponent): \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return data
    }
}
