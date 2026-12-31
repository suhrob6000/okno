import CryptoKit
import Network
import XCTest
@testable import OknoCore

final class ReleaseTests: XCTestCase {
    let github = ReleaseSource(override: nil)

    func testVersionsCompareByNumber() {
        XCTAssertTrue(Version("0.7.10")! > Version("v0.7.9")!)
        XCTAssertEqual(Version("0.8"), Version("0.8.0"))
        XCTAssertFalse(Version("0.8.0")! > Version("0.8")!)
        XCTAssertTrue(Version("1.0")! > Version("0.99.99")!)
        for bad in ["", "v", "1..2", "0.8-beta", "1.2.3.4.5", "-1"] { XCTAssertNil(Version(bad), bad) }
    }

    private func item(_ tag: String, draft: Bool = false, sum: Bool = true, host: String = "https://github.com/suhrob6000/okno/releases/download") -> [String: Any] {
        let name = "Okno-\(tag.dropFirst()).dmg"
        let assets = [name] + (sum ? [name + ".sha256"] : []) + ["qemu.tar.xz"]
        return ["tag_name": tag, "draft": draft, "prerelease": true, "body": "**\(tag)**", "html_url": "https://github.com/suhrob6000/okno/releases/tag/\(tag)",
                "assets": assets.map { ["name": $0, "size": 10, "browser_download_url": "\(host)/\(tag)/\($0)"] }]
    }
    func testPicksNewestInstallableRelease() throws {
        let list = [item("v0.7.9"), item("v0.7.10"), item("v0.9.0", draft: true), item("v0.8.0", sum: false), item("nightly"),
                    item("v0.9.1", host: "http://github.com/suhrob6000/okno/releases/download"), item("v0.9.2", host: "https://github.com/other/okno/releases/download"),
                    item("v0.9.3", host: "https://example.com/suhrob6000/okno/releases/download")]
        let found = try XCTUnwrap(Release.newest(in: JSONSerialization.data(withJSONObject: list), source: github))
        XCTAssertEqual(found.version, Version("0.7.10"))
        XCTAssertEqual(found.image.lastPathComponent, "Okno-0.7.10.dmg")
        XCTAssertNil(try Release.newest(in: Data("[]".utf8), source: github))
        XCTAssertThrowsError(try Release.newest(in: Data("{}".utf8), source: github))
    }

    func testOverrideIsOnlyThisMacAndRequestIsAnonymous() {
        for bad in ["https://example.com/x", "http://10.0.0.1/x", "http://localhost/x", "file:///x", ""] { XCTAssertFalse(ReleaseSource(override: bad).isTest, bad) }
        XCTAssertTrue(ReleaseSource(override: "http://127.0.0.1:9/x").isTest)
        XCTAssertEqual(github.request(github.list).allHTTPHeaderFields, ["User-Agent": "Okno", "Accept-Language": "en"])
        XCTAssertTrue(github.trustsRedirect(URL(string: "https://release-assets.githubusercontent.com/a")!))
        XCTAssertFalse(github.trustsRedirect(URL(string: "https://evilgithubusercontent.com/a")!))
        XCTAssertFalse(github.trustsRedirect(URL(string: "http://github.com/a")!))
    }

    func testChecksumFile() {
        let sum = String(repeating: "Ab", count: 32)
        XCTAssertEqual(Release.parse(checksum: "\(sum)  a.dmg\n", file: "a.dmg"), sum.lowercased())
        XCTAssertNil(Release.parse(checksum: "\(sum)  b.dmg\n", file: "a.dmg"))
        XCTAssertNil(Release.parse(checksum: "1234  a.dmg", file: "a.dmg"))
    }

    // MARK: Загрузка с сервера, который обрывает связь

    private func download(_ body: Data, sum: String? = nil, cut: Int = .max, ranges: Bool = true, drops: Int = 0) async throws -> (Data, [Int]) {
        let server = try CuttingServer(body: body, sum: sum ?? SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined(), cut: cut, ranges: ranges, drops: drops)
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)"
        let release = Release(version: Version("9.0")!, notes: "", page: URL(string: base)!, image: URL(string: base + "/Okno-9.0.dmg")!, checksum: URL(string: base + "/Okno-9.0.dmg.sha256")!, size: Int64(body.count))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let file = try await release.download(to: folder, source: ReleaseSource(override: base), progress: { _ in })
            return (try Data(contentsOf: file), server.offsets)
        } catch {
            XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [], "после ошибки файлов быть не должно")
            throw error
        }
    }
    private let body = Data((0..<900_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 7) })

    func testDownloadResumesAfterBreaks() async throws {
        let (data, offsets) = try await download(body, cut: 400_000)
        XCTAssertEqual(data, body)
        XCTAssertGreaterThan(offsets.count, 1)
        XCTAssertGreaterThan(offsets.last!, 0)
    }
    func testDownloadStartsOverWhenServerIgnoresRange() async throws {
        let (data, offsets) = try await download(body, cut: 400_000, ranges: false)
        XCTAssertEqual(data, body)
        XCTAssertEqual(offsets, [0, 0])
    }
    /// VPN рвёт соединение ещё до ответа.
    func testCheckSurvivesDroppedConnections() async throws {
        let (data, _) = try await download(body, drops: 3)
        XCTAssertEqual(data, body)
    }
    func testWrongChecksumIsRejected() async {
        do { _ = try await download(body, sum: String(repeating: "0", count: 64)); XCTFail("должна быть ошибка") }
        catch { XCTAssertTrue(error is OknoError) }
    }

    // MARK: Замена программы

    private func app(_ folder: URL, _ version: String, id: String = "local.test.app") throws -> URL {
        let app = folder.appendingPathComponent("Okno.app"), macos = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macos.appendingPathComponent("Okno").path)
        let plist = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Okno", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        return app
    }
    private func image(_ root: URL, _ version: String, id: String = "local.test.app", spoil: Bool = false) throws -> URL {
        let folder = root.appendingPathComponent("src-\(UUID().uuidString)"), dmg = root.appendingPathComponent("\(UUID().uuidString).dmg")
        let app = try app(folder, version, id: id)
        if spoil { try Data("x".utf8).write(to: app.appendingPathComponent("Contents/MacOS/extra")) }
        try Shell.run("/usr/bin/hdiutil", ["create", "-quiet", "-volname", "OknoTest", "-srcfolder", folder.path, "-fs", "HFS+", "-format", "UDRO", dmg.path])
        return dmg
    }

    func testReplacesAppAndKeepsOldOnAnyFailure() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), place = root.appendingPathComponent("Applications")
        defer { try? fm.removeItem(at: root) }
        let app = try app(place, "0.7.2"), nine = Version("9.0")!
        func version() -> Version? { AppReplacement.info(app)?.version }
        func clean() throws { XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path), ["Okno.app"]) }

        for bad in try [image(root, "9.0", spoil: true), image(root, "9.0", id: "local.other.app"), image(root, "8.0")] {
            XCTAssertThrowsError(try AppReplacement.install(image: bad, over: app, version: nine))
            XCTAssertEqual(version(), Version("0.7.2")); try clean()
        }
        let good = try image(root, "9.0")
        // Ошибка уже после замены: прежняя версия возвращается.
        XCTAssertThrowsError(try AppReplacement.install(image: good, over: app, version: nine) { XCTAssertEqual(AppReplacement.info($0)?.version, nine); throw OknoError("сбой") })
        XCTAssertEqual(version(), Version("0.7.2")); try clean()
        try Shell.run("/usr/bin/codesign", ["--verify", "--strict", app.path])

        var old = try AppReplacement.install(image: good, over: app, version: nine)
        XCTAssertEqual(version(), nine)
        try AppReplacement.undo(old, app: app)
        XCTAssertEqual(version(), Version("0.7.2")); try clean()

        // Новая версия не открылась: возвращаем прежнюю. Открылась: прежнюю убираем.
        for (open, wanted) in [("/usr/bin/false", Version("0.7.2")), ("/usr/bin/true", nine)] {
            old = try AppReplacement.install(image: good, over: app, version: nine)
            try AppReplacement.relaunch(app, staging: old, pid: 99_999_999, open: open)
            for _ in 0..<50 where fm.fileExists(atPath: old.path) { usleep(100_000) }
            XCTAssertEqual(version(), wanted); try clean()
        }
        // Старше или та же — не ставим.
        XCTAssertThrowsError(try AppReplacement.install(image: good, over: app, version: nine))
    }

    func testObstacles() throws {
        XCTAssertEqual(AppReplacement.obstacle(for: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/Okno.app")), .translocated)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), app = folder.appendingPathComponent("Okno.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path); try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(AppReplacement.obstacle(for: app))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        XCTAssertEqual(AppReplacement.obstacle(for: app), .noAccess)
        // Запуск прямо с образа диска.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), mount = root.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try Shell.run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount.path, image(root, "1.0").path])
        defer { _ = try? Shell.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path]); try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(AppReplacement.obstacle(for: mount.appendingPathComponent("Okno.app")), .readOnlyDisk)
    }
}

/// HTTP-сервер для проверок: отдаёт не больше cut байт за подключение и закрывает его.
/// Без ranges он не умеет продолжать, поэтому обрывает только первое подключение.
private final class CuttingServer: @unchecked Sendable {
    private let listener: NWListener, queue = DispatchQueue(label: "test.http")
    private var seen: [Int] = [], left = 0
    var offsets: [Int] { queue.sync { seen } }
    var port: UInt16 { listener.port!.rawValue }

    init(body: Data, sum: String, cut: Int, ranges: Bool, drops: Int) throws {
        left = drops
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self, queue] c in
            c.start(queue: queue)
            if let self, self.left > 0 { self.left -= 1; c.forceCancel(); return }
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let text = String(decoding: data ?? Data(), as: UTF8.self)
                var out: Data
                if text.contains(".sha256 ") {
                    let line = "\(sum)  Okno-9.0.dmg\n"
                    out = Data("HTTP/1.1 200 OK\r\nContent-Length: \(line.utf8.count)\r\nConnection: close\r\n\r\n\(line)".utf8)
                } else {
                    var from = 0
                    if ranges, let r = text.range(of: "bytes=") { from = Int(text[r.upperBound...].prefix { $0.isNumber }) ?? 0 }
                    self?.seen.append(from)
                    let head = from > 0 ? "206 Partial Content\r\nContent-Range: bytes \(from)-\(body.count - 1)/\(body.count)" : "200 OK"
                    out = Data("HTTP/1.1 \(head)\r\nContent-Length: \(body.count - from)\r\nConnection: close\r\n\r\n".utf8) + body[from...].prefix(ranges || self?.seen.count == 1 ? cut : .max)
                }
                c.send(content: out, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw OknoError("сервер не запустился") }
    }
    func stop() { listener.cancel() }
}
