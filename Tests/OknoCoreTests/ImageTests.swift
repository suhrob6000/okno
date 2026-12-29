import XCTest
@testable import OknoCore

final class ImageTests: XCTestCase {
    func testNewestLTSSkipsInterimAndFutureReleases() {
        let page = ["22.04.5", "24.04", "24.04.5", "25.10", "26.04", "26.04.1", "27.04", "28.04"].map { "<a href=\"\($0)/\">" }.joined()
        let now = ISO8601DateFormatter().date(from: "2026-12-29T00:00:00Z")!
        XCTAssertEqual(ImageCatalog.newestLTS(page, now: now), "26.04.1")
        XCTAssertNil(ImageCatalog.newestLTS("<html>", now: now))
    }
    func testPicksNewestImageAndIgnoresPaths() throws {
        let a = String(repeating: "a", count: 64), b = String(repeating: "b", count: 64)
        let sums = "\(a) *ubuntu-26.04-desktop-arm64.iso\n\(b) *ubuntu-26.04.1-desktop-arm64.iso\n\(a) *../ubuntu-99.04-desktop-arm64.iso\n\(a)  ubuntu-26.04.1-live-server-arm64.iso\n"
        let folder = URL(string: "https://x.test/f/")!
        let image = try ImageCatalog.pick(Data(sums.utf8), folder: folder) { $0.hasSuffix("-desktop-arm64.iso") }
        XCTAssertEqual(image.file, "ubuntu-26.04.1-desktop-arm64.iso")
        XCTAssertEqual(image.sum, .sha256(b))
        XCTAssertEqual(image.url.absoluteString, "https://x.test/f/ubuntu-26.04.1-desktop-arm64.iso")
        XCTAssertThrowsError(try ImageCatalog.pick(Data("нет".utf8), folder: folder) { _ in true })
    }
    func testWindowsCatalogPicksARM64ConsumerFromMicrosoftOnly() throws {
        func file(_ name: String, _ arch: String, _ language: String, _ host: String) -> String {
            "<File id=\"1\"><FileName>\(name)</FileName><LanguageCode>\(language)</LanguageCode><Architecture>\(arch)</Architecture><Size>10</Size><Sha1>\(String(repeating: "C", count: 40))</Sha1><FilePath>http://\(host)/\(name)</FilePath></File>"
        }
        let ms = "dl.delivery.mp.microsoft.com"
        let xml = Data([file("x64_CLIENTCONSUMER_ru.esd", "x64", "ru-ru", ms), file("CLIENTBUSINESS_ru.esd", "ARM64", "ru-ru", ms), file("bad_CLIENTCONSUMER_ru.esd", "ARM64", "ru-ru", "evilmicrosoft.com"),
                        file("CLIENTCONSUMER_en.esd", "ARM64", "en-us", ms), file("CLIENTCONSUMER_ru.esd", "ARM64", "ru-ru", ms)].joined().utf8)
        let image = try ImageCatalog.windows(in: xml, language: "ru-RU")
        XCTAssertEqual(image?.file, "CLIENTCONSUMER_ru.esd")
        XCTAssertEqual(image?.size, 10)
        XCTAssertEqual(image?.sum, .sha1(String(repeating: "c", count: 40)))
        XCTAssertNil(try ImageCatalog.windows(in: xml, language: "de-de"))
    }
    func testLinuxArguments() {
        var vm = VMConfig(name: "Ubuntu", cpus: 4, memoryGB: 4, diskGB: 40, windowsISO: "/x/u.iso", driversISO: nil)
        vm.system = .ubuntu
        var ro = SharedFolder(path: "/a/Читать, только"); ro.readOnly = true
        vm.shares = [SharedFolder(path: "/a/Docs"), ro]
        let args = QEMU(system: "/q/s", img: "/q/i", firmwareCode: "/q/c", firmwareVars: "/q/v")
            .arguments(for: vm, paths: VMPaths(root: URL(fileURLWithPath: "/vms"), id: vm.id))
        XCTAssertTrue(args.contains("base=utc"))
        XCTAssertTrue(args.contains("local,id=okno0,security_model=none,path=/a/Docs"))
        XCTAssertTrue(args.contains("local,id=okno1,security_model=none,path=/a/Читать,, только,readonly=on"))
        XCTAssertFalse(args.joined().contains("guestfwd"))
        XCTAssertTrue(args.joined().contains("cdwin"))
        XCTAssertFalse(args.joined().contains("cdtools"))
        XCTAssertTrue(args.joined().contains("org.qemu.guest_agent.0"))
        vm.installing = false
        let installed = QEMU(system: "/q/s", img: "/q/i", firmwareCode: "/q/c", firmwareVars: "/q/v").arguments(for: vm, paths: VMPaths(root: URL(fileURLWithPath: "/vms"), id: vm.id)).joined()
        XCTAssertFalse(installed.contains("cdwin"))
        XCTAssertTrue(installed.contains("cdtools"))
        XCTAssertEqual(LinuxTools.list(vm.shares), "okno0\trw\tDocs\nokno1\tro\tЧитать только\n")
    }
    func testOldMachinesAreWindows() throws {
        var vm = VMConfig(name: "w", cpus: 2, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil)
        XCTAssertTrue(vm.isWindows)
        vm.system = .debian
        XCTAssertEqual(try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(vm)).system, .debian)
    }
    /// Настоящий образ hdiutil: файл больше 4 ГБ не нужен, проверяется загрузочная запись.
    func testBootRecordGetsFullLength() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir.appendingPathComponent("t/sources"), withIntermediateDirectories: true)
        let boot = dir.appendingPathComponent("t/boot.bin"), iso = dir.appendingPathComponent("o.iso")
        try Data(repeating: 7, count: 1_720_320).write(to: boot)
        try Shell.run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-iso", "-udf", "-default-volume-name", "T", "-eltorito-boot", boot.path, "-no-emul-boot", "-eltorito-platform", "0xEF", "-o", iso.path, dir.path + "/t"])
        try WindowsImage.fixBootSize(iso, image: boot)
        let d = try Data(contentsOf: iso), at = Int(d.u32(17 * 2048 + 71)) * 2048 + 32
        XCTAssertEqual(d.u16(at + 6), 3360)
        let start = Int(d.u32(at + 8)) * 2048
        XCTAssertEqual(d[start..<(start + 1_720_320)], try Data(contentsOf: boot)[...])
    }
    func testLinuxInstallIsSeenInFirmware() throws {
        let fm = FileManager.default, file = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: file) }
        func check(_ path: String, _ expected: Bool) throws {
            try (Data(count: 4097) + path.data(using: .utf16LittleEndian)! + Data([0, 0, 0xff, 0xff])).write(to: file)
            XCTAssertEqual(LinuxTools.isInstalled(vars: file), expected, path)
        }
        try check("", false)
        try check("\\EFI\\BOOT\\BOOTAA64.EFI", false)
        try check("\\EFI\\debian\\shimaa64.efi", true)
        try check("\\EFI\\ubuntu\\shimaa64.efi", true)
        XCTAssertFalse(LinuxTools.isInstalled(vars: URL(fileURLWithPath: "/нет")))
    }
    func testUnavailableFoldersAreFound() {
        XCTAssertEqual(LinuxTools.unavailable([SharedFolder(path: "/tmp"), SharedFolder(path: "/нет такой")]).map(\.path), ["/нет такой"])
    }
    func testAgentQueueKeepsMessagesWhole() {
        var q = AgentQueue()
        q.add(Data(repeating: 1, count: 5000))
        q.add(Data([3]))
        q.tokens = 1
        XCTAssertEqual(q.next()?.count, 2048)
        XCTAssertNil(q.next())
        q.latest = Data([8]); q.latest = Data([9])   // окно тянут мышью посреди передачи картинки
        q.tokens = 9
        XCTAssertEqual(q.next()?.count, 2048)
        XCTAssertEqual(q.next()?.count, 904)
        XCTAssertEqual(q.next(), Data([9]))
        XCTAssertEqual(q.next(), Data([3]))
        XCTAssertNil(q.next())
        XCTAssertEqual(q.tokens, 5)
    }
    /// Локальный сервер обрывает связь посреди файла: загрузка должна продолжиться с того же места.
    func testDownloadResumesAndRejectsWrongSum() async throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = """
        import http.server,re,sys
        D=bytes(range(256))*4096
        class H(http.server.BaseHTTPRequestHandler):
            n=0
            def do_GET(s):
                r=s.headers.get('Range'); a=int(re.findall(r'\\d+',r)[0]) if r else 0
                if s.path=='/wifi': s.send_response(200); s.send_header('Content-Length','5'); s.end_headers(); s.wfile.write(b'login'); return
                if a>=len(D): s.send_response(416); s.send_header('Content-Length','0'); s.end_headers(); return
                s.send_response(206 if r else 200); s.send_header('Content-Length',str(len(D)-a))
                if r: s.send_header('Content-Range','bytes %d-%d/%d'%(a,len(D)-1,len(D)))
                s.end_headers()
                H.n+=1; b=D[a:]
                s.wfile.write(b[:300000] if H.n<3 else b); s.wfile.flush(); s.close_connection=True
            def log_message(s,*a): pass
        h=http.server.HTTPServer(('127.0.0.1',0),H); print(h.server_port,flush=True); h.serve_forever()
        """
        let server = Process(), pipe = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-I", "-c", script]
        server.standardOutput = pipe
        try server.run()
        defer { server.terminate() }
        let port = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let data = Data((0..<4096).flatMap { _ in (0...255).map { UInt8($0) } })
        let file = dir.appendingPathComponent("want")
        try data.write(to: file)
        let sum = String(decoding: try Shell.run("/usr/bin/shasum", ["-a", "256", file.path]), as: UTF8.self).prefix(64)
        let url = URL(string: "http://127.0.0.1:\(port)/a.iso")!
        let got = try await Downloader.fetch(SystemImage(url: url, file: "a.iso", sum: .sha256(String(sum))), to: dir) { _, _ in }
        XCTAssertEqual(try Data(contentsOf: got), data)
        do { _ = try await Downloader.fetch(SystemImage(url: url, file: "b.iso", sum: .sha256(String(repeating: "0", count: 64))), to: dir) { _, _ in }; XCTFail("сумма не проверена") } catch {}
        XCTAssertFalse(fm.fileExists(atPath: dir.path + "/b.iso"))
        XCTAssertFalse(fm.fileExists(atPath: dir.path + "/b.iso.part"))
        // Файл уже скачан целиком, но Okno закрыли до проверки суммы: заново не качаем.
        try data.write(to: dir.appendingPathComponent("c.iso.part"))
        let whole = try await Downloader.fetch(SystemImage(url: url, file: "c.iso", sum: .sha256(String(sum))), to: dir) { _, _ in }
        XCTAssertEqual(try Data(contentsOf: whole), data)
        // Страница входа в чужой Wi-Fi не должна стереть скачанное.
        let part = dir.appendingPathComponent("d.iso.part")
        try data.prefix(1000).write(to: part)
        let wifi = SystemImage(url: URL(string: "http://127.0.0.1:\(port)/wifi")!, file: "d.iso", sum: .sha256(String(sum)), size: Int64(data.count))
        let task = Task { try await Downloader.fetch(wifi, to: dir) { _, _ in } }
        try await Task.sleep(for: .seconds(1))
        task.cancel()
        _ = try? await task.value
        XCTAssertEqual(try Data(contentsOf: part), data.prefix(1000))
    }
    func testOnlyOwnImagesAreRemoved() {
        for name in ["ubuntu-26.04.1-desktop-arm64.iso", "debian-13.8.0-arm64-netinst.iso.part",
                     "26100.4349.250607-1500.ge_release_svc_refresh_CLIENTCONSUMER_RET_A64FRE_ru-ru.iso", "26100.4349.250607-1500.ge_release_svc_refresh_CLIENTCONSUMER_RET_A64FRE_ru-ru.esd.part"] {
            XCTAssertTrue(ImageCatalog.isDownloaded(name), name)
        }
        for name in ["Windows11_ARM64.iso", "virtio-win.iso", "my-ubuntu-desktop-arm64.iso", "debian.iso", "отчёт.part"] { XCTAssertFalse(ImageCatalog.isDownloaded(name), name) }
    }
    func testStopEndsRunningTool() throws {
        let stop = Stop(), start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { stop.stop() }
        XCTAssertThrowsError(try Shell.run("/bin/sleep", ["20"], stop: stop)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertThrowsError(try Shell.run("/bin/sleep", ["20"], stop: stop))   // и следующую программу не начинает
    }
}
