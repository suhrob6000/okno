import CryptoKit
import Foundation

/// Номер версии вида 0.7.3; недостающие части считаются нулями.
public struct Version: Comparable, CustomStringConvertible, Sendable {
    public let parts: [Int]
    public init?(_ text: String) {
        let clean = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let numbers = clean.split(separator: ".", omittingEmptySubsequences: false).map { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) ? Int($0) : nil }
        guard !numbers.isEmpty, numbers.count <= 4, !numbers.contains(nil) else { return nil }
        parts = numbers.compactMap { $0 }
    }
    private var trimmed: [Int] { Array(parts.reversed().drop { $0 == 0 }.reversed()) }
    public static func == (a: Version, b: Version) -> Bool { a.trimmed == b.trimmed }
    public static func < (a: Version, b: Version) -> Bool { a.trimmed.lexicographicallyPrecedes(b.trimmed) }
    public var description: String { parts.map(String.init).joined(separator: ".") }
}

/// Откуда берутся выпуски. Вместо GitHub можно указать только этот же Mac, и только для проверок.
public struct ReleaseSource: Sendable {
    static let repository = "suhrob6000/okno"
    public let list: URL
    public let page = URL(string: "https://github.com/\(repository)/releases")!
    let local: Bool

    public init(override: String? = ProcessInfo.processInfo.environment["OKNO_RELEASES"]) {
        if let url = override.flatMap(URL.init), url.scheme == "http", url.host == "127.0.0.1" {
            list = url; local = true
        } else {
            list = URL(string: "https://api.github.com/repos/\(Self.repository)/releases?per_page=30")!; local = false
        }
    }
    public var isTest: Bool { local }

    /// Файлы выпуска лежат только в самом репозитории.
    func trusts(_ url: URL) -> Bool {
        if local { return url.scheme == "http" && url.host == "127.0.0.1" && url.port == list.port }
        return url.scheme == "https" && url.host == "github.com" && url.port == nil && url.path.hasPrefix("/\(Self.repository)/releases/download/")
    }
    /// GitHub перенаправляет загрузку на своё хранилище.
    func trustsRedirect(_ url: URL) -> Bool {
        if trusts(url) { return true }
        return !local && url.scheme == "https" && ["api.github.com", "github.com"].contains(url.host) || !local && url.scheme == "https" && url.host?.hasSuffix(".githubusercontent.com") == true
    }

    /// В запросе нет ничего о пользователе.
    func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        r.setValue("Okno", forHTTPHeaderField: "User-Agent")
        r.setValue("en", forHTTPHeaderField: "Accept-Language")
        return r
    }
}

public struct Release: Equatable, Sendable {
    public let version: Version
    public let notes: String
    public let page: URL
    public let image: URL
    public let checksum: URL
    public let size: Int64

    /// Самый новый выпуск, у которого есть и образ, и его сумма. Предварительные подходят, черновики — нет.
    public static func newest(in data: Data, source: ReleaseSource) throws -> Release? {
        struct Item: Decodable {
            struct Asset: Decodable { var name: String, size: Int64, browser_download_url: URL }
            var tag_name: String, draft: Bool, body: String?, html_url: URL, assets: [Asset]
        }
        return try JSONDecoder().decode([Item].self, from: data).compactMap { item -> Release? in
            guard !item.draft, let version = Version(item.tag_name) else { return nil }
            let name = "Okno-\(item.tag_name.hasPrefix("v") ? String(item.tag_name.dropFirst()) : item.tag_name).dmg"
            guard let image = item.assets.first(where: { $0.name == name }), let sum = item.assets.first(where: { $0.name == name + ".sha256" }),
                  image.size > 0, source.trusts(image.browser_download_url), source.trusts(sum.browser_download_url) else { return nil }
            return Release(version: version, notes: item.body ?? "", page: item.html_url, image: image.browser_download_url, checksum: sum.browser_download_url, size: image.size)
        }.max { $0.version < $1.version }
    }

    public static func newest(_ source: ReleaseSource) async throws -> Release? {
        try newest(in: await fetch(source.list, source), source: source)
    }

    static func fetch(_ url: URL, _ source: ReleaseSource) async throws -> Data {
        let session = URLSession(configuration: .ephemeral, delegate: RedirectGuard(source), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        // VPN и прокси иногда рвут соединение ещё при подключении: одна неудача ничего не значит.
        var attempt = 1, answer: (Data, URLResponse)?
        while answer == nil {
            do { answer = try await session.data(for: source.request(url)) }
            catch let error as URLError where attempt < 4 && ![.cancelled, .notConnectedToInternet, .timedOut].contains(error.code) {
                try await Task.sleep(for: .milliseconds(500 * attempt))
                attempt += 1
            }
        }
        let (data, response) = answer!
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw OknoError(String(localized: "GitHub сейчас не отвечает на запрос. Попробуйте позже.")) }
        return data
    }

    /// Формат shasum: сумма, пробелы, имя файла.
    static func parse(checksum text: String, file: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " *")) }
            if words.count == 2, words[1] == file, words[0].count == 64, words[0].allSatisfy(\.isHexDigit) { return words[0].lowercased() }
        }
        return nil
    }

    static func sha256(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Скачивает образ в папку и сверяет сумму. Начатая загрузка продолжается с того же места.
    public func download(to folder: URL, source: ReleaseSource, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let fm = FileManager.default, name = image.lastPathComponent
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let sum = try await Self.fetch(checksum, source)
        guard let wanted = Self.parse(checksum: String(decoding: sum, as: UTF8.self), file: name) else { throw OknoError(String(localized: "В выпуске нет контрольной суммы, поэтому Okno его не установит.")) }
        let part = folder.appendingPathComponent(name + ".part"), file = folder.appendingPathComponent(name)
        func length() -> Int64 { ((try? fm.attributesOfItem(atPath: part.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        if (try? Self.sha256(file)) == wanted { return file }
        // Пять неудач подряд без единого нового байта — сети нет.
        var failures = 0
        while length() < size {
            let before = length()
            do { try await PartDownload(url: image, file: part, from: before, limit: size, source: source, progress: progress).run() }
            catch {
                try Task.checkCancellation()
                if error is OknoError { throw error }
                failures = length() > before ? 1 : failures + 1
                if failures >= 5 { throw error }
                try await Task.sleep(for: .seconds(failures))
            }
        }
        guard length() == size, try Self.sha256(part) == wanted else {
            try? fm.removeItem(at: part)
            throw OknoError(String(localized: "Скачанный файл не совпал с контрольной суммой. Okno удалило его и ничего не изменило."))
        }
        try? fm.removeItem(at: file)
        try fm.moveItem(at: part, to: file)
        return file
    }
}

private class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let source: ReleaseSource
    init(_ source: ReleaseSource) { self.source = source }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(source.trustsRedirect) == true ? request : nil)
    }
}

/// Одно подключение: дописывает файл с указанного места.
private final class PartDownload: RedirectGuard, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL, file: URL, from: Int64, limit: Int64, progress: @Sendable (Int64) -> Void
    private var handle: FileHandle?, done: Int64 = 0, problem: Error?, finish: CheckedContinuation<Void, Error>?

    init(url: URL, file: URL, from: Int64, limit: Int64, source: ReleaseSource, progress: @escaping @Sendable (Int64) -> Void) {
        self.url = url; self.file = file; self.from = from; self.limit = limit; self.progress = progress
        super.init(source)
    }
    func run() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        var request = source.request(url)
        if from > 0 { request.setValue("bytes=\(from)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { finish = $0; task.resume() }
        } onCancel: { task.cancel() }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            let http = response as? HTTPURLResponse, code = http?.statusCode ?? 0
            // Сервер мог ответить другим куском: тогда склеивать нельзя.
            let continues = code == 206 && http?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(from)-") == true
            guard code == 200 || continues else {
                throw (500...599).contains(code) ? URLError(.badServerResponse) : OknoError(String(localized: "Не удалось скачать обновление: сервер ответил \(code)."))
            }
            if !continues || !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            handle = try FileHandle(forWritingTo: file)
            done = Int64(try handle!.seekToEnd())
            completionHandler(.allow)
        } catch { problem = error; completionHandler(.cancel) }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard problem == nil else { return }
        do {
            done += Int64(data.count)
            guard done <= limit else { throw OknoError(String(localized: "Файл обновления больше, чем указано в выпуске. Okno его не установит.")) }
            try handle?.write(contentsOf: data)
            progress(done)
        } catch { problem = error; dataTask.cancel() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        // Сервер закрыл соединение раньше времени: продолжим со следующего подключения.
        let short: Error? = problem == nil && error == nil && done < limit ? URLError(.networkConnectionLost) : nil
        if let bad = problem ?? error ?? short { finish?.resume(throwing: bad) } else { finish?.resume() }
        finish = nil
    }
}

/// Замена установленной программы версией из образа.
public enum AppReplacement {
    public enum Obstacle: Equatable, Sendable { case translocated, readOnlyDisk, noAccess }

    public static func obstacle(for app: URL) -> Obstacle? {
        if app.path.contains("/AppTranslocation/") { return .translocated }
        if (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true { return .readOnlyDisk }
        let fm = FileManager.default
        return [app, app.deletingLastPathComponent()].allSatisfy { fm.isWritableFile(atPath: $0.path) } ? nil : .noAccess
    }

    static func info(_ app: URL) -> (id: String, version: Version, system: Version?)? {
        // Bundle запоминает прежнее содержимое, поэтому читаем файл сами.
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String, let version = (plist["CFBundleShortVersionString"] as? String).flatMap(Version.init) else { return nil }
        return (id, version, (plist["LSMinimumSystemVersion"] as? String).flatMap(Version.init))
    }

    static func check(_ app: URL, id: String, version: Version, newerThan old: Version) throws {
        do { try Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) }
        catch { throw OknoError(String(localized: "Подпись новой версии повреждена. Okno ничего не изменило.")) }
        guard let new = info(app), new.id == id, new.version == version, new.version > old else { throw OknoError(String(localized: "В образе не та программа или не та версия. Okno ничего не изменило.")) }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        if let needs = new.system, needs > Version("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")! { throw OknoError(String(localized: "Новой версии нужна macOS \(needs.description) или новее.")) }
    }

    /// Ставит новую версию на место старой одним действием файловой системы. Возвращает папку с прежней версией:
    /// её удаляют, когда новая запустилась. При любой ошибке на месте остаётся прежняя.
    public static func install(image: URL, over app: URL, version: Version, verify: ((URL) throws -> Void)? = nil) throws -> URL {
        let fm = FileManager.default
        guard let old = info(app) else { throw OknoError(String(localized: "Okno не нашло само себя: \(app.path)")) }
        let test = verify ?? { try check($0, id: old.id, version: version, newerThan: old.version) }
        let mount = fm.temporaryDirectory.appendingPathComponent("okno-update-\(UUID().uuidString)")
        // Рядом с программой: переставлять можно только в пределах одного диска.
        let staging = app.deletingLastPathComponent().appendingPathComponent(".okno-update-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }
        let fresh = staging.appendingPathComponent(app.lastPathComponent)
        do {
            try Shell.run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path])
            do {
                defer { _ = try? Shell.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path]) }
                let source = mount.appendingPathComponent("Okno.app")
                try check(source, id: old.id, version: version, newerThan: old.version)
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                try Shell.run("/usr/bin/ditto", [source.path, fresh.path])
            }
            try check(fresh, id: old.id, version: version, newerThan: old.version)
            try swap(fresh, app)
            do { try test(app) } catch { try swap(fresh, app); throw error }
        } catch { try? fm.removeItem(at: staging); throw error }
        return staging
    }

    private static func swap(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw OknoError(String(localized: "macOS не дала заменить программу: \(String(cString: strerror(errno)))"))
        }
    }
    /// Возвращает прежнюю версию из папки, которую вернула install.
    public static func undo(_ staging: URL, app: URL) throws {
        try swap(staging.appendingPathComponent(app.lastPathComponent), app)
        try? FileManager.default.removeItem(at: staging)
    }

    /// Отдельный процесс: ждёт выхода Okno, открывает новую версию и убирает прежнюю. Если новая не открылась, возвращает прежнюю.
    public static func relaunch(_ app: URL, staging: URL, pid: Int32 = getpid(), open: String = "/usr/bin/open") throws {
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        old="$3/$(basename "$2")"
        if "$4" "$2"; then rm -rf "$3"
        else mv "$2" "$3/failed.app" && mv "$old" "$2" && rm -rf "$3"; "$4" "$2"; fi
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "okno-update", String(pid), app.path, staging.path, open]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
