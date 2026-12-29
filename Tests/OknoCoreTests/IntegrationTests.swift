import AppKit
import XCTest
@testable import Okno
@testable import OknoCore

final class IntegrationTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { SharedFolderServer.clear(url) }
        return url
    }

    func testDailySnapshotsKeepManualOnes() {
        let day = 86400.0, now = Date(timeIntervalSince1970: 100 * day)
        func snap(_ name: String, _ age: Double) -> Snapshot { Snapshot(id: name, name: name, date: (100 - age) * day) }
        let all = [snap("Авто 4", 4), snap("мой", 50), snap("Авто 1", 1), snap("Авто 2", 2), snap("Авто 3", 3)]
        let due = LiveSnapshots.plan(all, keep: 3, now: now)
        XCTAssertTrue(due.create)
        XCTAssertEqual(due.delete.map(\.name), ["Авто 3", "Авто 4"])   // новый займёт третье место
        let fresh = LiveSnapshots.plan(all + [snap("Авто 0", 0.1)], keep: 3, now: now)
        XCTAssertFalse(fresh.create)
        XCTAssertEqual(fresh.delete.map(\.name), ["Авто 3", "Авто 4"])
        XCTAssertTrue(LiveSnapshots.plan(all, keep: 0, now: now).delete.isEmpty)
        XCTAssertTrue(LiveSnapshots.plan([], keep: 3, now: now).create)
    }

    func testVolumesAppearAndDisappear() throws {
        try XCTSkipUnless(SharedFolderServer.isAvailable)
        let base = try temp(), docs = base.appendingPathComponent("KINGSTON")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let server = try SharedFolderServer(folders: [SharedFolder(path: docs.path)], folder: base.appendingPathComponent("smb"))
        try server.show(volumes: [URL(fileURLWithPath: "/Volumes/KINGSTON")])
        XCTAssertEqual(server.volumes(), ["KINGSTON 2": "/Volumes/KINGSTON"])
        XCTAssertEqual(try server.windowsPaths(for: [URL(fileURLWithPath: "/Volumes/KINGSTON/а/б.txt")]), ["\\\\Mac\\Home\\KINGSTON 2\\а\\б.txt"])
        try server.show(volumes: [])
        XCTAssertEqual(server.volumes(), [:])
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.appendingPathComponent("smb/root/KINGSTON").path))
    }

    func testOpenedCopyIsReadOnly() throws {
        try XCTSkipUnless(SharedFolderServer.isAvailable)
        let base = try temp(), file = base.appendingPathComponent("отчёт.xlsx")
        try Data([1]).write(to: file)
        let server = try SharedFolderServer(folders: [], folder: base.appendingPathComponent("smb"))
        let path = try XCTUnwrap(server.windowsPaths(for: [file], readOnly: true).first)
        let copy = server.exchange.appendingPathComponent(path.components(separatedBy: "\\").suffix(2).joined(separator: "/"))
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: copy.path))
        XCTAssertTrue(FileManager.default.isWritableFile(atPath: file.path))
    }

    func testLauncherIsSignedAppWithIconAndAddress() throws {
        let folder = try temp()
        let launcher = Launcher(name: "Some/App: 1", path: "C:\\x.lnk")
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let app = try LauncherApps.create(launcher, icon: context.makeImage(), program: URL(fileURLWithPath: "/usr/bin/true"), in: folder)
        XCTAssertEqual(app.lastPathComponent, "Some-App- 1.app")
        XCTAssertEqual(NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["OknoURL"] as? String, "okno://launch/\(launcher.id.uuidString)")
        XCTAssertNotNil(NSImage(contentsOf: app.appendingPathComponent("Contents/Resources/icon.icns")))
        XCTAssertNoThrow(try Shell.run("/usr/bin/codesign", ["-v", app.path]))
        XCTAssertNotEqual(try LauncherApps.create(launcher, icon: nil, program: URL(fileURLWithPath: "/usr/bin/true"), in: folder), app)
    }

    func testNetworkArguments() {
        var vm = VMConfig(name: "x", cpus: 2, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil)
        vm.forwards = [PortForward(host: 1, guest: 2), PortForward(host: 3, guest: 4)]
        vm.forwards[1].lan = true
        let q = QEMU(system: "", img: "", firmwareCode: "/a/b", firmwareVars: "")
        let paths = VMPaths(root: URL(fileURLWithPath: "/tmp"), id: vm.id)
        let plain = q.arguments(for: vm, paths: paths).joined(separator: " ")
        XCTAssertTrue(plain.contains("hostfwd=tcp:127.0.0.1:1-:2,hostfwd=tcp::3-:4"))
        XCTAssertFalse(plain.contains("net1"))
        XCTAssertTrue(q.arguments(for: vm, paths: paths, bridge: true).joined(separator: " ").contains("netdev=net1"))
    }
}
