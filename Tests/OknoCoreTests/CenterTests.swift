import XCTest
@testable import Okno
@testable import OknoCore

final class CenterTests: XCTestCase {
    private let mini = HostResources(totalCores: 10, performanceCores: 4, memoryGB: 16)

    func testProfilesFitTheMac() throws {
        func r(_ p: Profile, _ h: HostResources) throws -> [Int] { let v = try XCTUnwrap(p.resources(h)); return [v.cpus, v.memoryGB] }
        XCTAssertEqual(try [Profile.eco, .balanced, .performance, .maximum, .auto].map { try r($0, mini) }, [[2, 4], [4, 6], [6, 8], [8, 10], [4, 6]])
        XCTAssertEqual(try r(.maximum, HostResources(totalCores: 8, performanceCores: 4, memoryGB: 8)), [6, 5])
        XCTAssertEqual(try r(.auto, HostResources(totalCores: 16, performanceCores: 12, memoryGB: 128)), [8, 8])
        XCTAssertNil(Profile.custom.resources(mini))
    }

    func testOldAndFutureConfigsOpen() throws {
        var vm = VMConfig(name: "x", cpus: 3, memoryGB: 5, diskGB: 64, windowsISO: nil, driversISO: nil)
        vm.profile = .performance
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(vm)) as? [String: Any])
        let old = try JSONDecoder().decode(VMConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.profile, .performance)
        // Ресурсы прежнего профиля остаются, меняется только подпись.
        XCTAssertEqual([Host.honest(old).cpus, Host.honest(old).memoryGB], [3, 5])
        XCTAssertEqual(Host.honest(old).profile, .custom)
        json["profile"] = "future"
        XCTAssertEqual(try JSONDecoder().decode(VMConfig.self, from: JSONSerialization.data(withJSONObject: json)).profile, .custom)
    }

    func testAutomaticProfileLearns() {
        var load = LoadRecord()
        for _ in 0..<100 { load.add(cpu: 90, usedGB: 5.5) }
        XCTAssertEqual(load.next(cpus: 4, memoryGB: 6, host: mini).memoryGB, 6)   // мало данных
        for _ in 0..<100 { load.add(cpu: 90, usedGB: 5.5) }
        XCTAssertTrue(load.next(cpus: 4, memoryGB: 6, host: mini) == (6, 8))
        var quiet = LoadRecord()
        for i in 0..<300 { quiet.add(cpu: i % 100 == 0 ? 100 : 3, usedGB: 2) }   // редкий всплеск не считается
        XCTAssertTrue(quiet.next(cpus: 6, memoryGB: 8, host: mini) == (5, 7))
        XCTAssertTrue(quiet.next(cpus: 4, memoryGB: 4, host: mini) == (4, 4))
        var huge = LoadRecord()
        for _ in 0..<300 { huge.add(cpu: 100, usedGB: 30) }
        XCTAssertTrue(huge.next(cpus: 8, memoryGB: 10, host: mini) == (8, 10))
    }

    func testMemoryFitsWhatMacHasFree() {
        XCTAssertEqual(mini.fit(6, freePercent: 70), 6)
        XCTAssertEqual(mini.fit(8, freePercent: 45), 6)    // свободно 7 ГБ
        XCTAssertEqual(mini.fit(8, freePercent: 5), 6)     // не меньше чем на два
        XCTAssertEqual(mini.fit(5, freePercent: 0), 4)
        XCTAssertEqual(mini.fit(4, freePercent: 0), 4)
    }

    func testEditionAndPasswordInAnswerFile() throws {
        let doc = try XMLDocument(xmlString: AnswerFile.xml(hasDrivers: true, account: "Иван", password: "a<b>&\"1", edition: .pro))
        func values(_ path: String) throws -> [String?] { try doc.nodes(forXPath: path).map(\.stringValue) }
        XCTAssertEqual(try values("//*[local-name()='MetaData']/*[local-name()='Value']"), ["Windows 11 Pro"])
        XCTAssertEqual(try values("//*[local-name()='Password']/*[local-name()='Value']"), ["a<b>&\"1"])
        XCTAssertFalse(AnswerFile.xml(hasDrivers: true, account: "Иван").contains("ImageInstall"))
        for bad in [" a", "a ", "a\nb", String(repeating: "x", count: 128)] { XCTAssertFalse(SetupPassword.valid(bad)) }
    }

    /// После установки пароля нет ни в одном файле машины.
    func testPasswordDisappearsAfterInstallation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var vm = VMConfig(name: "x", cpus: 2, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil)
        vm.account = "User"
        let paths = VMPaths(root: root, id: vm.id), secret = Data("Tr0ub4dor-test".utf8)
        try SetupPassword.save(String(decoding: secret, as: UTF8.self), paths: paths)
        let mode = try FileManager.default.attributesOfItem(atPath: SetupPassword.file(paths).path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        func leaked() throws -> [String] {
            try FileManager.default.contentsOfDirectory(at: paths.folder, includingPropertiesForKeys: nil).filter { try Data(contentsOf: $0).range(of: secret) != nil }.map(\.lastPathComponent).sorted()
        }
        try AnswerFile.refresh(for: vm, paths: paths)
        XCTAssertEqual(AnswerFile.version(on: paths), try AnswerFile.version(), "по ней Okno узнаёт устаревший агент")
        XCTAssertEqual(try leaked(), ["answer.iso", "setup.secret"])
        XCTAssertNil(String(decoding: try JSONEncoder().encode(vm), as: UTF8.self).range(of: "Tr0ub4dor"))
        vm.installing = false
        try AnswerFile.refresh(for: vm, paths: paths)
        XCTAssertEqual(try leaked(), [])
        XCTAssertFalse(SetupPassword.exists(paths))
    }

    func testReportHasNothingPersonal() throws {
        var vm = VMConfig(name: "Касса Пушкинская", cpus: 4, memoryGB: 6, diskGB: 64, windowsISO: "/Users/ivan.petrov/Downloads/win.iso", driversISO: nil)
        vm.account = "Buhgalter"
        vm.sharedFolders = [SharedFolder(path: "/Users/ivan.petrov/Зарплата 2026")]
        vm.launchers = [Launcher(name: "Секретная программа", path: "C:\\Secret App\\run.exe")]
        let log = """
        qemu: /Users/ivan.petrov/Library/Application Support/Okno/5A1C2B3D-0000-4000-8000-123456789ABC/disk.qcow2: No space left on device
        fsdev 'path=/Volumes/KINGSTON Ivan/Зарплата 2026/Отчёт за май.xlsx': denied
        file:///Users/ivan.petrov/x.pdf and ~/Documents/личное.docx, C:\\Users\\Buhgalter\\Desktop\\Договор аренды.doc and \\\\Mac\\Home\\Зарплата 2026\\a.xls
        mail ivan.petrov@example.com, host 192.168.1.17, mac 52:54:00:12:34:56, ip fe80:1:2:3:4:5:6:7
        password=Qwerty123 "token": "\(vm.token)" key: ABCDE-12345-FGHIJ-67890-KLMNO пароль: котик
        Открыт «Договор с ООО Ромашка» и смета.xlsx, Касса Пушкинская, Секретная программа, Иван Петров
        virtio: neptune device lost, error 0x887a0005 at frame 1024
        <Okno marker> /Users/ivan.petrov/Applications/Okno.app/Contents/x
        """
        let clean = Redactor(secrets: Diagnostics.secrets([vm]) + ["Иван Петров"], home: "/Users/ivan.petrov", bundle: "/Users/ivan.petrov/Applications/Okno.app").clean(log.decomposedStringWithCanonicalMapping)
        for word in ["ivan", "Иван", "Петров", "Зарплата", "Отчёт", "личное", "Buhgalter", "Договор", "Ромашка", "смета", "Касса", "Секретная", "example.com",
                     "192.168", "52:54", "fe80", "Qwerty", "ABCDE", "котик", "KINGSTON", "5A1C2B3D", String(vm.token.prefix(8))] {
            XCTAssertNil(clean.range(of: word, options: .caseInsensitive), "\(word) осталось в:\n\(clean)")
        }
        // Полезное остаётся.
        XCTAssertEqual(Redactor(secrets: ["Run", "Дом"], home: "/Users/x1").clean("running, run: Дом, домен"), "running, <name>: <name>, домен")
        XCTAssertTrue(clean.contains("neptune device lost, error 0x887a0005 at frame 1024"), clean)
        XCTAssertTrue(clean.contains("virtio"))
        let summary = Diagnostics.summary(vm, number: 1, state: "off")
        for word in ["Касса", "Buhgalter", "Зарплата", "Секретная", vm.token, "ivan"] { XCTAssertFalse(summary.contains(word)) }
        XCTAssertTrue(summary.contains("memoryGB = 6") && summary.contains("folders = 1"))
    }

    func testReportZip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        try Diagnostics.zip(["report.txt": "привет"], to: url)
        XCTAssertEqual(String(decoding: try Shell.run("/usr/bin/unzip", ["-p", url.path, "Okno-report/report.txt"]), as: UTF8.self), "привет")
        XCTAssertEqual(String(decoding: try Shell.run("/usr/bin/unzip", ["-Z1", url.path]), as: UTF8.self).split(separator: "\n").count, 2)
    }
}
