import XCTest
@testable import OknoCore

final class BackupTests: XCTestCase {
    func testDueAndExtra() {
        var plan = BackupPlan(folder: "/x"), now = Date(timeIntervalSince1970: 1_000_000_000)
        XCTAssertTrue(Backup.isDue(plan, last: nil, now: now))
        XCTAssertFalse(Backup.isDue(plan, last: now.addingTimeInterval(-6 * 86400), now: now))
        XCTAssertTrue(Backup.isDue(plan, last: now.addingTimeInterval(-7 * 86400), now: now))
        plan.days = 0
        XCTAssertFalse(Backup.isDue(plan, last: nil, now: now))
        let all = (0..<4).map { BackupCopy(folder: URL(fileURLWithPath: "/\($0)"), date: now.addingTimeInterval(Double($0)), size: 1) }
        XCTAssertEqual(Backup.extra(all, keep: 2).map(\.id), ["/1", "/0"])
        XCTAssertEqual(Backup.extra(all, keep: 0).count, 3)   // последнюю копию не удаляем никогда
        now = .now
    }
    func testProgress() {
        XCTAssertEqual(Backup.share("    (0.00/100%)\r    (12.50/100%)\r"), 0.125)
        XCTAssertNil(Backup.share("    (12.5"))
    }

    func testCopyAndRestore() throws {
        guard let qemu = QEMU.locate() else { throw XCTSkip("Нет движка QEMU") }
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("root"), target = base.appendingPathComponent("target")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        var vm = VMConfig(name: "W", cpus: 4, memoryGB: 4, diskGB: 1, windowsISO: nil, driversISO: nil)
        vm.pinned = [Launcher(name: "a", path: "b")]
        vm.startsWithApp = true
        var plan = BackupPlan(folder: target.path)
        plan.keep = 1
        vm.backup = plan
        let paths = VMPaths(root: root, id: vm.id)
        try fm.createDirectory(at: paths.folder, withIntermediateDirectories: true)
        let raw = base.appendingPathComponent("raw")
        try Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: raw)
        try Shell.run(qemu.img, ["convert", "-f", "raw", "-O", "qcow2", raw.path, paths.disk.path])
        try Shell.run(qemu.img, ["snapshot", "-c", "s", paths.disk.path])
        try Data([1, 2, 3]).write(to: paths.vars)
        try JSONEncoder().encode(vm).write(to: paths.config)
        let before = try Data(contentsOf: paths.disk)

        // Недоделанная копия прошлого раза не считается и убирается.
        let home = Backup.home(vm, in: target)
        try fm.createDirectory(at: home.appendingPathComponent("2026-01-01 00-00-00.partial"), withIntermediateDirectories: true)
        let first = try Backup.create(vm, paths: paths, qemu: qemu, plan: plan, socket: nil, now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(Backup.list(vm, in: target).map(\.date), [first.date])
        let second = try Backup.create(vm, paths: paths, qemu: qemu, plan: plan, socket: nil)
        XCTAssertEqual(Backup.list(vm, in: target).map(\.date), [second.date])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.path).count, 1)
        XCTAssertFalse(fm.fileExists(atPath: paths.folder.appendingPathComponent("backup.tmp").path))
        XCTAssertEqual(try Data(contentsOf: paths.disk), before)

        let back = try Backup.restore(second, name: "N", root: root, qemu: qemu), new = VMPaths(root: root, id: back.id)
        XCTAssertNotEqual(back.id, vm.id)
        XCTAssertEqual(back.name, "N")
        XCTAssertEqual(back.token, vm.token)
        XCTAssertTrue(back.pinned.isEmpty && !back.startsWithApp && back.backup == nil)
        XCTAssertEqual(try Data(contentsOf: new.vars), Data([1, 2, 3]))
        XCTAssertNoThrow(try Shell.run(qemu.img, ["compare", "-q", paths.disk.path, new.disk.path]))

        plan.folder = base.appendingPathComponent("нет").path
        XCTAssertThrowsError(try Backup.create(vm, paths: paths, qemu: qemu, plan: plan, socket: nil))
        let stop = Stop()
        stop.stop()
        plan.folder = target.path
        XCTAssertThrowsError(try Backup.create(vm, paths: paths, qemu: qemu, plan: plan, socket: nil, stop: stop))
        XCTAssertEqual(Backup.list(vm, in: target).map(\.date), [second.date])   // остановленная копия прежнюю не вытеснила
    }
}
