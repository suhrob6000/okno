import XCTest
@testable import OknoCore

final class CoreTests: XCTestCase {
    let qemu = QEMU(system: "/q/s", img: "/q/i", firmwareCode: "/q/code.fd", firmwareVars: "/q/vars.fd")

    func testInstallMediaOnlyWhileInstalling() {
        var vm = VMConfig(name: "a,b", cpus: 4, memoryGB: 8, diskGB: 64, windowsISO: "/x/win,1.iso", driversISO: nil)
        let paths = VMPaths(root: URL(fileURLWithPath: "/vms"), id: vm.id)
        var args = qemu.arguments(for: vm, paths: paths).joined(separator: " ")
        XCTAssertTrue(args.contains("-name a,,b"))
        XCTAssertTrue(args.contains("win,,1.iso"))
        XCTAssertTrue(args.contains("answer.iso"))
        vm.installing = false
        args = qemu.arguments(for: vm, paths: paths).joined(separator: " ")
        XCTAssertFalse(args.contains("cdwin"))
    }

    func testSocketPathFitsLimit() {
        XCTAssertLessThan(VMPaths(root: URL(fileURLWithPath: "/"), id: UUID()).socket.path.utf8.count, 104)
    }

    func testAnswerFileIsValidXML() throws {
        for drivers in [true, false] {
            let doc = try XMLDocument(xmlString: AnswerFile.xml(hasDrivers: drivers))
            XCTAssertEqual(doc.rootElement()?.elements(forName: "settings").count, 2)
        }
    }

    func testLocalAccountInAnswerFile() throws {
        let names = "//*[local-name()='LocalAccount']/*[local-name()='Name']"
        let doc = try XMLDocument(xmlString: AnswerFile.xml(hasDrivers: true, account: " Иван & Co "))
        XCTAssertEqual(try doc.nodes(forXPath: names).map(\.stringValue), ["Иван & Co"])
        for name in [nil, "", "a/b", "Guest"] {
            XCTAssertEqual(try XMLDocument(xmlString: AnswerFile.xml(hasDrivers: true, account: name)).nodes(forXPath: names).count, 0)
        }
        XCTAssertFalse(VMConfig.validAccount(String(repeating: "a", count: 21)))
        XCTAssertFalse(VMConfig.validAccount("..."))
    }

    func testAnswerISOContainsFileAndIsNotARMInstaller() throws {
        let iso = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iso")
        defer { try? FileManager.default.removeItem(at: iso) }
        try AnswerFile.buildISO(at: iso, hasDrivers: true, token: "secret-token")
        let data = try Data(contentsOf: iso)
        XCTAssertNotNil(data.range(of: Data("BypassTPMCheck".utf8)))
        XCTAssertNotNil(data.range(of: Data("class Agent".utf8)))
        XCTAssertNotNil(data.range(of: Data("secret-token".utf8)))
        XCTAssertFalse(try ISOCheck.isARM64(iso.path))
    }

    func testQMPSkipsEvents() throws {
        let sock = NSTemporaryDirectory() + "okno-t\(Int.random(in: 1000...9999)).sock"
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-I", "-c", """
        import socket,sys,json
        s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1)
        c,_=s.accept(); f=c.makefile('rw')
        def w(o): f.write(json.dumps(o)+'\\r\\n'); f.flush()
        w({'QMP':{}}); f.readline(); w({'return':{}})
        cmd=json.loads(f.readline()); w({'event':'STOP'}); w({'return':{'got':cmd['execute']}})
        """, sock]
        try server.run()
        defer { server.terminate(); try? FileManager.default.removeItem(atPath: sock) }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: sock) { usleep(50_000) }
        usleep(100_000)
        let result = try QMP.execute("query-status", socket: sock) as? [String: String]
        XCTAssertEqual(result?["got"], "query-status")
    }

    func testCommandsFitWindowsLimit() throws {
        for drivers in [true, false] {
            let doc = try XMLDocument(xmlString: AnswerFile.xml(hasDrivers: drivers))
            for path in try doc.nodes(forXPath: "//*[local-name()='Path']") {
                XCTAssertLessThan(path.stringValue!.count, 259)
            }
        }
    }

    private func python(_ code: String, _ args: [String]) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", "-c", code] + args
        try p.run()
        return p
    }

    func testRFBDecodesPixelsCursorResizeAndSendsKeys() throws {
        let sock = NSTemporaryDirectory() + "okno-r\(Int.random(in: 1000...9999)).sock"
        let server = try python("""
        import socket,sys,struct
        s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(1)
        c,_=s.accept(); f=c.makefile('rb')
        P=struct.pack
        c.sendall(b'RFB 003.008\\n'); assert f.read(12)==b'RFB 003.008\\n'
        c.sendall(b'\\1\\1'); f.read(1); c.sendall(P('>I',0)); f.read(1)
        c.sendall(P('>HH',4,2)+bytes(16)+P('>I',1)+b'x')
        f.read(20); h=f.read(4); n=struct.unpack('>H',h[2:])[0]; f.read(4*n)
        r=f.read(10); assert r==P('>BBHHHH',3,0,0,0,4,2)
        px=bytes(range(32))
        c.sendall(b'\\0\\0'+P('>H',2)+P('>HHHHi',0,0,4,2,0)+px+P('>HHHHi',1,0,2,1,-239)+b'\\7'*8+b'\\x80')
        r=f.read(10); assert r[1]==1
        c.sendall(b'\\0\\0'+P('>H',1)+P('>HHHHi',1,0,8,6,-308)+b'\\1\\0\\0\\0'+bytes(16))
        r=f.read(10); assert r==P('>BBHHHH',3,0,0,0,8,6)
        k=f.read(12); assert k==P('>BBHII',255,0,1,0,0x1e),k
        """, [sock])
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: sock) { usleep(25_000) }
        usleep(100_000)
        defer { try? FileManager.default.removeItem(atPath: sock) }
        let resized = expectation(description: "resize"), closed = expectation(description: "closed")
        var sizes: [[Int]] = [], pixels = Data(), cursor: RFBClient.Cursor?
        let client = try RFBClient(socket: sock, handler: .init(
            resized: { sizes.append([$0, $1]); if sizes.count == 2 { resized.fulfill() } },
            pixels: { _, _, w, h, p in pixels = Data(bytes: p, count: w * h * 4) },
            copied: { _, _, _, _, _, _ in }, frame: {}, cursor: { cursor = $0 }, closed: { closed.fulfill() }))
        wait(for: [resized], timeout: 10)
        client.key(0x1e, down: true)
        wait(for: [closed], timeout: 10)
        server.waitUntilExit()
        XCTAssertEqual(server.terminationStatus, 0)
        XCTAssertEqual(sizes, [[4, 2], [8, 6]])
        XCTAssertEqual(pixels, Data(0..<32))
        XCTAssertEqual(cursor?.bgra, Data([7, 7, 7, 255, 0, 0, 0, 0]))
    }

    func testAgentServerRejectsWrongTokenAndTalksToRightOne() throws {
        let port = UInt16.random(in: 50000...60000)
        let server = AgentServer(port: port)
        server.authorize = { $0 == "good" }
        let clip = expectation(description: "clip"), gone = expectation(description: "gone")
        server.received = { link, message in
            XCTAssertEqual(link.token, "good")
            if message["t"] as? String == "hello" { link.send(["t": "ping"]) }
            if message["t"] as? String == "clip" { XCTAssertEqual(message["text"] as? String, "привет"); clip.fulfill() }
        }
        server.disconnected = { _ in gone.fulfill() }
        try server.start()
        defer { server.stop() }
        let client = try python("""
        import socket,sys,json,time
        def go():
            for i in range(50):
                try: return socket.create_connection(('127.0.0.1',int(sys.argv[1])),5)
                except OSError: time.sleep(.1)
        def w(c,o): c.sendall((json.dumps(o,ensure_ascii=False)+'\\n').encode())
        bad=go(); w(bad,{'t':'hello','token':'bad'})
        try: assert bad.recv(10)==b''
        except ConnectionResetError: pass
        c=go(); w(c,{'t':'hello','token':'good'})
        assert json.loads(c.makefile().readline())['t']=='ping'
        w(c,{'t':'clip','text':'привет'}); time.sleep(.3)
        """, [String(port)])
        wait(for: [clip, gone], timeout: 15)
        client.waitUntilExit()
        XCTAssertEqual(client.terminationStatus, 0)
    }
}

final class SharedFolderTests: XCTestCase {
    private func share(_ path: String, readOnly: Bool = false) -> SharedFolder {
        var f = SharedFolder(path: path); f.readOnly = readOnly; return f
    }

    func testNamesAreUniqueAndSafe() {
        let names = SharedFolderServer.unique([share("/a/Docs"), share("/b/docs"), share("/c/Home"), share("/d/a[b]%")]).map(\.name)
        XCTAssertEqual(names, ["Docs", "docs 2", "Home 2", "ab"])
    }

    /// Настоящий smbd через стандартный ввод, как его запускает QEMU.
    func testServesOnlyChosenFolders() throws {
        try XCTSkipUnless(SharedFolderServer.isAvailable)
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("okno-smb-\(UUID().uuidString.prefix(6))")
        defer { try? fm.removeItem(at: base) }
        let open = base.appendingPathComponent("Общая папка"), locked = base.appendingPathComponent("locked")
        for f in [open, locked] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
        try "привет".write(to: open.appendingPathComponent("файл.txt"), atomically: true, encoding: .utf8)
        let server = try SharedFolderServer(folders: [share(open.path), share(locked.path, readOnly: true)],
                                            folder: base.appendingPathComponent("srv"))
        if let tools = ProcessInfo.processInfo.environment["OKNO_TOOLS"] {
            XCTAssertTrue(server.command.hasPrefix("'\(tools)/bin/smbd'"), server.command)
        }
        let inetd = Process(), portPipe = Pipe()
        inetd.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        inetd.arguments = [URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path + "/inetd.py", server.command]
        inetd.standardOutput = portPipe
        try inetd.run()
        defer { inetd.terminate() }
        let port = String(decoding: portPipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        func client(_ name: String, _ command: String, password: String? = nil) throws -> (Int32, String) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/smbclient")
            p.arguments = ["//Mac/\(name)", "-I", "127.0.0.1", "-p", port, "-s", "/dev/null", "-m", "SMB3", "-U", "\(server.user)%\(password ?? server.password)", "-c", command]
            p.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": base.path]
            p.standardOutput = out; p.standardError = out
            try p.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return (p.terminationStatus, text)
        }
        let list = try client("Общая папка", "ls; mkdir new")
        XCTAssertTrue(list.1.contains("файл.txt"), list.1)
        XCTAssertTrue(fm.fileExists(atPath: open.appendingPathComponent("new").path), list.1)
        // Чтение и запись содержимого; ссылка наружу из общей папки не открывается.
        let secret = base.appendingPathComponent("secret.txt"), copy = base.appendingPathComponent("copy.txt")
        try "секрет".write(to: secret, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: open.appendingPathComponent("link.txt"), withDestinationURL: secret)
        _ = try client("Общая папка", "get файл.txt \(copy.path); put \(secret.path) new/written.txt")
        XCTAssertEqual(try? String(contentsOf: copy, encoding: .utf8), "привет")
        XCTAssertEqual(try? String(contentsOf: open.appendingPathComponent("new/written.txt"), encoding: .utf8), "секрет")
        try? fm.removeItem(at: copy)
        _ = try client("Общая папка", "get link.txt \(copy.path)")
        XCTAssertNotEqual(try? String(contentsOf: copy, encoding: .utf8), "секрет")
        let root = try client("Home", "ls")
        XCTAssertTrue(root.1.contains("Общая папка"), root.1)
        XCTAssertFalse(root.1.contains("locked"), root.1)
        _ = try client("Home", "mkdir stray; cd \"Общая папка\"; mkdir inside")
        XCTAssertTrue(fm.fileExists(atPath: open.appendingPathComponent("inside").path))
        XCTAssertFalse(fm.fileExists(atPath: server.folder.appendingPathComponent("root/stray").path))
        XCTAssertTrue(try client("locked", "ls").1.contains("blocks available"))
        _ = try client("locked", "mkdir no")
        XCTAssertFalse(fm.fileExists(atPath: locked.appendingPathComponent("no").path))
        let wrong = try client("Home", "ls", password: "wrong")
        XCTAssertTrue(wrong.1.contains("LOGON_FAILURE"), wrong.1)
        server.remove()
        XCTAssertFalse(fm.fileExists(atPath: server.folder.path))
        XCTAssertTrue(fm.fileExists(atPath: open.appendingPathComponent("файл.txt").path), "исходные файлы на месте")
    }

    func testOldConfigStillLoads() throws {
        let old = #"{"id":"11111111-2222-4333-8444-555555555555","name":"W","cpus":8,"memoryGB":8,"diskGB":256,"display":"virtio","installing":false,"token":"T","profile":"performance","mode":"window","sound":true,"microphone":false,"clipboard":true,"commandIsControl":true,"retina":false,"showTaskbar":false,"forwards":[]}"#
        let vm = try JSONDecoder().decode(VMConfig.self, from: Data(old.utf8))
        XCTAssertTrue(vm.accelerated)
        XCTAssertEqual(vm.onClose, .keep)
        XCTAssertEqual(vm.pauseAfter, 15)
        XCTAssertFalse(vm.startsWithApp)
    }

    func testAcceleratedArguments() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for file in ["bin/qemu", "bin/render-server", "Frameworks/qemu-aarch64-softmmu.framework/Versions/A/qemu-aarch64-softmmu"] {
            let url = folder.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let engine = try XCTUnwrap(Engine3D(folder: folder)), qemu = QEMU(system: "/q", img: "/i", firmwareCode: "/s/code.fd", firmwareVars: "/s/vars.fd")
        let vm = VMConfig(name: "W", cpus: 4, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil)
        let paths = VMPaths(root: folder, id: vm.id)
        let fast = qemu.arguments(for: vm, paths: paths, screen: (5120, 2880), engine: engine, discard: true)
        XCTAssertTrue(fast[0].hasSuffix("qemu-aarch64-softmmu"))
        XCTAssertFalse(fast.contains("-vnc"))
        XCTAssertTrue(fast.contains { $0.hasPrefix("virtio-ramfb-gl,") && $0.hasSuffix("xres=5120,yres=2880") })
        XCTAssertTrue(fast.contains { $0.contains("snapshot=on") })
        let plain = qemu.arguments(for: vm, paths: paths)
        XCTAssertEqual(plain[0], "-name")
        XCTAssertTrue(plain.contains("-vnc"))
        XCTAssertFalse(plain.contains { $0.contains("snapshot=on") || $0.contains("virtio-ramfb-gl") })
        XCTAssertNil(Engine3D(folder: folder.appendingPathComponent("нет")))
        XCTAssertFalse(fast.contains { $0.contains("venus") }, "без драйвера Vulkan на Mac")
        XCTAssertNil(engine.environment(cache: folder)["VK_DRIVER_FILES"])
        for file in ["share/vulkan/kosmickrisp.json", "graphics/vulkan_okno.dll", "driver/viogpu3d.inf"] {
            let url = folder.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("GRAPHICS \(file)".utf8).write(to: url)
        }
        func venus(_ vm: VMConfig) -> Bool { qemu.arguments(for: vm, paths: paths, engine: engine).contains { $0.contains(",venus=true") } }
        if #available(macOS 26, *) {
            XCTAssertTrue(venus(vm))
            XCTAssertNotNil(engine.environment(cache: folder)["VK_DRIVER_FILES"])
            var off = vm
            off.vulkan = false
            XCTAssertFalse(venus(off), "выключено в настройках")
            let graphics = try XCTUnwrap(engine.graphics), iso = folder.appendingPathComponent("a.iso")
            XCTAssertNotEqual(try AnswerFile.version(engine.driver, graphics), try AnswerFile.version(engine.driver), "Windows должна заметить переключение")
            try AnswerFile.buildISO(at: iso, hasDrivers: false, token: "t", gpu: engine.driver, graphics: graphics)
            XCTAssertNotNil(try Data(contentsOf: iso).range(of: Data("GRAPHICS graphics/vulkan_okno.dll".utf8)))
        } else {
            XCTAssertFalse(venus(vm))
            XCTAssertNil(engine.graphics)
        }
        XCTAssertNil(engine.qemu, "без прошивок движок неполный")
        for file in ["bin/qemu-img", "share/edk2-aarch64-code.fd", "share/edk2-arm-vars.fd"] {
            let url = folder.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let own = try XCTUnwrap(engine.qemu).arguments(for: vm, paths: paths)
        XCTAssertTrue(own[0].hasSuffix("qemu-aarch64-softmmu"))
        XCTAssertEqual(own[1], "-name")
        XCTAssertTrue(own.contains("-vnc"))
        XCTAssertTrue(own.contains { $0.hasPrefix("virtio-ramfb") })
        XCTAssertFalse(own.contains("ramfb"))
        var ready = vm; ready.display = .virtio   // с virtio-ramfb драйвер viogpudo показывает чёрный экран
        XCTAssertTrue(try XCTUnwrap(engine.qemu).arguments(for: ready, paths: paths).contains("virtio-gpu-pci"))
    }

    func testImportsForeignDiskAndGrowsIt() throws {
        guard let qemu = QEMU.locate() else { throw XCTSkip("Нет движка QEMU") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let machine = folder.appendingPathComponent("Win.pvm/harddisk.hdd")
        try FileManager.default.createDirectory(at: machine, withIntermediateDirectories: true)
        let disk = machine.appendingPathComponent("a.hds")
        try Shell.run(qemu.img, ["create", "-q", "-f", "parallels", disk.path, "2G"])
        let before = try Data(contentsOf: disk)
        var vm = VMConfig(name: "W", cpus: 4, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil)
        let paths = VMPaths(root: folder, id: vm.id)
        try qemu.importDisk(folder.appendingPathComponent("Win.pvm"), for: &vm, paths: paths)
        XCTAssertEqual(vm.diskGB, 2)
        XCTAssertEqual(try Data(contentsOf: disk), before)
        try qemu.growDisk(to: 3, paths: paths)
        let info = String(decoding: try Shell.run(qemu.img, ["info", "--output=json", paths.disk.path]), as: UTF8.self)
        XCTAssertTrue(info.contains("3221225472"))
        try Data([0]).write(to: machine.appendingPathComponent("b.hds"))   // второй диск — это снимок
        XCTAssertThrowsError(try QEMU.diskImage(in: folder.appendingPathComponent("Win.pvm")))
        XCTAssertThrowsError(try QEMU.diskImage(in: paths.config))
    }

    func testSpiceScancodes() {
        XCTAssertEqual(SpiceClient.scancode(0x1e, down: true), 0x1e)
        XCTAssertEqual(SpiceClient.scancode(0x1e, down: false), 0x9e)
        XCTAssertEqual(SpiceClient.scancode(0xd3, down: true), 0x53E0)
        XCTAssertEqual(SpiceClient.scancode(0xd3, down: false), 0xD3E0)
    }
}
