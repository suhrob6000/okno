import CryptoKit
import Foundation

/// Официальный образ системы: откуда скачать и какой должна быть сумма.
public struct SystemImage: Hashable, Sendable {
    public enum Sum: Hashable, Sendable { case sha1(String), sha256(String) }
    public var url: URL
    public var file: String
    public var sum: Sum
    public var size: Int64?
    public init(url: URL, file: String, sum: Sum, size: Int64? = nil) { self.url = url; self.file = file; self.sum = sum; self.size = size }
}

/// Адреса и суммы берутся по HTTPS у самих издателей: Microsoft, Canonical, Debian.
public enum ImageCatalog {
    /// Каталог, которым пользуется Media Creation Tool.
    static let windowsCatalog = URL(string: "https://go.microsoft.com/fwlink/?LinkId=2156292")!
    static let ubuntuReleases = URL(string: "https://cdimage.ubuntu.com/releases/")!
    static let debianFolder = URL(string: "https://cdimage.debian.org/debian-cd/current/arm64/iso-cd/")!
    public static let drivers = SystemImage(
        url: URL(string: "https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/archive-virtio/virtio-win-0.1.302-1/virtio-win-0.1.302.iso")!,
        file: "virtio-win-0.1.302.iso", sum: .sha256("303f7ae40dad495d6ae474fdc571df58958a4dbc5c37a522d80f9a203867949d"), size: 877_373_440)

    static func get(_ url: URL) async throws -> Data {
        var last: Error = OknoError("Нет ответа")
        for attempt in 0..<4 {
            if attempt > 0 { try await Task.sleep(for: .seconds(2)) }
            do {
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw OknoError(String(localized: "Сервер \(url.host ?? "") не отдал список образов")) }
                return data
            } catch is CancellationError { throw CancellationError() } catch { last = error }
        }
        throw last
    }

    /// language: код вида ru-ru.
    public static func windows(language: String) async throws -> SystemImage {
        let cab = try await get(windowsCatalog)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".cab")
        try cab.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let image = try windows(in: Shell.run("/usr/bin/bsdtar", ["-xOf", file.path, "products.xml"]), language: language) else {
            throw OknoError(String(localized: "Microsoft не предлагает Windows 11 ARM64 на этом языке"))
        }
        return image
    }

    static func windows(in xml: Data, language: String) throws -> SystemImage? {
        // Каталог в 2 МБ: полный разбор в XMLDocument не нужен, записи File плоские.
        let text = String(decoding: xml, as: UTF8.self)
        func value(_ tag: String, _ body: Substring) -> String? {
            guard let a = body.range(of: "<\(tag)>"), let b = body.range(of: "</\(tag)>", range: a.upperBound..<body.endIndex) else { return nil }
            return String(body[a.upperBound..<b.lowerBound])
        }
        var rest = text[...]
        while let a = rest.range(of: "<File "), let b = rest.range(of: "</File>", range: a.upperBound..<rest.endIndex) {
            let body = rest[a.upperBound..<b.lowerBound]
            rest = rest[b.upperBound...]
            guard value("LanguageCode", body)?.lowercased() == language.lowercased(), value("Architecture", body)?.uppercased() == "ARM64",
                  let name = value("FileName", body), name.contains("CLIENTCONSUMER"), !name.contains("/"),
                  let url = value("FilePath", body).flatMap({ URL(string: $0) }), url.host?.hasSuffix(".microsoft.com") == true,
                  let sum = value("Sha1", body), sum.count == 40 else { continue }
            return SystemImage(url: url, file: name, sum: .sha1(sum.lowercased()), size: value("Size", body).flatMap { Int64($0) })
        }
        return nil
    }

    public static func ubuntu() async throws -> SystemImage {
        guard let version = newestLTS(String(decoding: try await get(ubuntuReleases), as: UTF8.self)) else { throw OknoError(String(localized: "Не удалось найти выпуск Ubuntu")) }
        let folder = ubuntuReleases.appendingPathComponent("\(version)/release/")
        return try pick(await get(folder.appendingPathComponent("SHA256SUMS")), folder: folder) { $0.hasPrefix("ubuntu-") && $0.hasSuffix("-desktop-arm64.iso") }
    }
    public static func debian() async throws -> SystemImage {
        try pick(await get(debianFolder.appendingPathComponent("SHA256SUMS")), folder: debianFolder) { $0.hasPrefix("debian-") && $0.hasSuffix("-arm64-netinst.iso") }
    }

    /// Выпуски с долгой поддержкой: апрель чётного года.
    static func newestLTS(_ page: String, now: Date = .now) -> String? {
        let year = Calendar(identifier: .gregorian).component(.year, from: now) % 100
        return page.matches(of: #/href="(\d\d)\.04(\.\d+)?/"/#).filter { Int($0.1)! % 2 == 0 && Int($0.1)! <= year }
            .map { "\($0.1).04\($0.2 ?? "")" }.max { $0.compare($1, options: .numeric) == .orderedAscending }
    }
    static func pick(_ sums: Data, folder: URL, _ test: (String) -> Bool) throws -> SystemImage {
        let all = String(decoding: sums, as: UTF8.self).split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, parts[0].count == 64 else { return nil }
            return (String(parts[0]).lowercased(), parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " *")))
        }.filter { test($0.1) && !$0.1.contains("/") }
        guard let best = all.max(by: { $0.1.compare($1.1, options: .numeric) == .orderedAscending }) else { throw OknoError(String(localized: "На сервере нет подходящего образа ARM64")) }
        return SystemImage(url: folder.appendingPathComponent(best.1), file: best.1, sum: .sha256(best.0))
    }
}

extension ImageCatalog {
    /// Файлы, которые Okno скачало или собрало само. Чужие образы в той же папке не считаются.
    public static func isDownloaded(_ name: String) -> Bool {
        let base = name.hasSuffix(".part") ? String(name.dropLast(5)) : name
        return base.wholeMatch(of: #/(ubuntu-[\d.]+-desktop-arm64\.iso|debian-[\d.]+-arm64-netinst\.iso|[\w.\-]+_CLIENTCONSUMER_RET_A64FRE_[\w\-]+\.(esd|iso))/#.ignoresCase()) != nil
    }
}

/// Загрузка большого файла: обрыв связи и перезапуск Okno её не сбрасывают.
public final class Downloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let progress: @Sendable (_ done: Int64, _ total: Int64) -> Void
    private let part: URL
    private var output: FileHandle?
    private var done: Int64 = 0, total: Int64 = 0
    private var failure: Error?
    private var full = false
    private let size: Int64?, reserve: Int64
    private var waiting: CheckedContinuation<Void, Error>?

    private init(part: URL, size: Int64?, reserve: Int64, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.part = part; self.size = size; self.reserve = reserve; self.progress = progress
    }

    /// reserve: сколько места должно остаться на Mac после загрузки.
    public static func fetch(_ image: SystemImage, to folder: URL, reserve: Int64 = 2 << 30, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        let fm = FileManager.default, target = folder.appendingPathComponent(image.file)
        if fm.fileExists(atPath: target.path) { return target }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = target.appendingPathExtension("part")
        let loader = Downloader(part: part, size: image.size, reserve: reserve, progress: progress)
        var idle = 0
        while true {
            let before = size(part)
            if let all = image.size, before == all { break }
            do { try await loader.run(image.url); break }
            catch is CancellationError { throw CancellationError() }
            catch let error as OknoError { throw error }
            catch {
                try Task.checkCancellation()
                idle = size(part) > before ? 0 : idle + 1
                if idle >= 8 { throw error }
                try await Task.sleep(for: .seconds(min(20, 2 + idle * 3)))
            }
        }
        guard try hash(part, image.sum) else {
            try? fm.removeItem(at: part)
            throw OknoError(String(localized: "Файл скачался с ошибкой: контрольная сумма не совпала. Попробуйте ещё раз."))
        }
        try fm.moveItem(at: part, to: target)
        return target
    }
    private static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func run(_ url: URL) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 7 * 86400
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let have = Self.size(part)
        if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        failure = nil
        full = false
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in waiting = c; task.resume() }
        } onCancel: { task.cancel() }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
            let file = try FileHandle(forWritingTo: part)
            switch code {
            case 206:
                done = Int64(try file.seekToEnd())
                let range = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") ?? ""
                guard range.hasPrefix("bytes \(done)-") else { throw URLError(.badServerResponse) }
            case 200:
                // Страница входа в чужой Wi-Fi тоже отвечает 200: скачанное из-за неё не теряем.
                if let size, response.expectedContentLength != size { throw URLError(.badServerResponse) }
                try file.truncate(atOffset: 0); done = 0
            // Продолжать нечего: файл уже целый, это решит контрольная сумма.
            case 416: full = true; return completionHandler(.cancel)
            case 500...: throw URLError(.badServerResponse)
            default: throw OknoError(String(localized: "Сервер ответил ошибкой \(code)"))
            }
            let left = max(0, response.expectedContentLength)
            total = done + left
            let free = try part.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
            guard free > left + reserve else { throw OknoError(String(localized: "На диске Mac не хватает места для загрузки")) }
            output = file
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }
    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try output?.write(contentsOf: data); done += Int64(data.count); progress(done, total) }
        catch { failure = OknoError(error.localizedDescription); dataTask.cancel() }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? output?.close()
        output = nil
        let c = waiting
        waiting = nil
        if full { c?.resume() }
        else if let failure { c?.resume(throwing: failure) }
        else if let error { c?.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : error) }
        else { c?.resume() }
    }

    static func hash(_ url: URL, _ sum: SystemImage.Sum) throws -> Bool {
        func run<H: HashFunction>(_ kind: H.Type) throws -> String {
            var h = H()
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            while let chunk = try autoreleasepool(invoking: { try file.read(upToCount: 4 << 20) }), !chunk.isEmpty { h.update(data: chunk); try Task.checkCancellation() }
            return h.finalize().map { String(format: "%02x", $0) }.joined()
        }
        switch sum {
        case .sha1(let s): return try run(Insecure.SHA1.self) == s
        case .sha256(let s): return try run(SHA256.self) == s
        }
    }
}

/// Microsoft отдаёт Windows файлом ESD. Загрузочный образ из него собираем сами, как это делает Media Creation Tool.
public enum WindowsImage {
    /// Столько места нужно сборке сверх скачанного файла.
    public static let space: Int64 = 9 << 30

    public static func build(esd: URL, to iso: URL, stop: Stop? = nil, step: @Sendable (String) -> Void = { _ in }) throws {
        guard let wim = Tools.path("wimlib-imagex") else { throw OknoError("В приложении нет wimlib") }
        let fm = FileManager.default
        let free = try esd.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
        guard free > space else { throw OknoError(String(localized: "Для сборки образа Windows нужно ещё 9 ГБ на диске Mac. Освободите место и продолжите: скачанное сохранится.")) }
        let dir = iso.deletingLastPathComponent().appendingPathComponent("build-\(UUID().uuidString)")
        let tree = dir.appendingPathComponent("tree"), out = dir.appendingPathComponent("out.iso")
        try fm.createDirectory(at: tree, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        step(String(localized: "Распаковываю установщик Windows…"))
        // 1 — файлы установочного диска, 2 и 3 — среда установки, дальше редакции Windows.
        try Shell.run(wim, ["apply", esd.path, "1", tree.path, "--no-acls", "--no-attributes"], stop: stop)
        let sources = tree.appendingPathComponent("sources")
        for old in ["boot.wim", "install.wim", "install.esd"] { try? fm.removeItem(at: sources.appendingPathComponent(old)) }
        try Shell.run(wim, ["export", esd.path, "2", sources.path + "/boot.wim", "--compress=LZX"], stop: stop)
        try Shell.run(wim, ["export", esd.path, "3", sources.path + "/boot.wim", "--compress=LZX", "--boot"], stop: stop)
        step(String(localized: "Собираю редакции Windows…"))
        let info = String(decoding: try Shell.run(wim, ["info", esd.path], stop: stop), as: UTF8.self)
        guard let count = info.firstMatch(of: #/Image Count:\s+(\d+)/#).flatMap({ Int($0.1) }), count >= 4, count < 100 else { throw OknoError(String(localized: "Неизвестное устройство образа Windows")) }
        // Копия APFS бесплатна, а мягкое удаление лишь убирает служебные части из списка: пережимать 4 ГБ не нужно.
        let install = sources.appendingPathComponent("install.esd")
        try fm.copyItem(at: esd, to: install)
        for _ in 0..<3 { try Shell.run(wim, ["delete", install.path, "1", "--soft"], stop: stop) }
        let boot = tree.appendingPathComponent("efi/microsoft/boot/efisys_noprompt.bin")
        guard fm.fileExists(atPath: boot.path) else { throw OknoError(String(localized: "Неизвестное устройство образа Windows")) }
        step(String(localized: "Собираю загрузочный образ…"))
        try Shell.run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-iso", "-udf", "-default-volume-name", "OKNO_WIN",
                                           "-hide-iso", sources.path, "-eltorito-boot", boot.path,
                                           "-no-emul-boot", "-eltorito-platform", "0xEF", "-o", out.path, tree.path], stop: stop)
        try fixBootSize(out, image: boot)
        if stop?.stopped == true { throw CancellationError() }
        try? fm.removeItem(at: iso)
        try fm.moveItem(at: out, to: iso)
    }

    /// hdiutil записывает длину загрузочной части в 4 сектора, и прошивка видит обрезанный диск. Ставим настоящую.
    static func fixBootSize(_ iso: URL, image: URL) throws {
        let file = try FileHandle(forUpdating: iso)
        defer { try? file.close() }
        try file.seek(toOffset: 17 * 2048 + 71)
        guard let at = try file.read(upToCount: 4), at.count == 4 else { throw OknoError("Нет загрузочной записи") }
        let entry = UInt64(at.u32(0)) * 2048 + 32
        try file.seek(toOffset: entry)
        guard try file.read(upToCount: 1) == Data([0x88]) else { throw OknoError("Нет загрузочной записи") }
        let size = try FileManager.default.attributesOfItem(atPath: image.path)[.size] as? Int ?? 0
        try file.seek(toOffset: entry + 6)
        try file.write(contentsOf: le16(UInt16(min(size / 512, 65535))))
    }
}
