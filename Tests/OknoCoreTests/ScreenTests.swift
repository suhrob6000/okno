import XCTest
@testable import OknoCore

final class ScreenTests: XCTestCase {
    private func machine() -> VMConfig { VMConfig(name: "a", cpus: 4, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil) }

    func testFollowsWindowByDefault() {
        let s = machine().guestScreen(width: 1283, height: 801, k: 2, coherence: false)
        XCTAssertEqual([s.width, s.height, s.scale], [2560, 1602, 200])
    }
    func testKeepsChosenScreenExceptInCoherence() {
        var vm = machine()
        vm.screenSize = ScreenSize(width: 1920, height: 1200)
        var s = vm.guestScreen(width: 1280, height: 800, k: 2, coherence: false)
        XCTAssertEqual([s.width, s.height, s.scale], [1920, 1200, 150])
        vm.screenScale = 125
        s = vm.guestScreen(width: 1280, height: 800, k: 2, coherence: false)
        XCTAssertEqual(s.scale, 125)
        s = vm.guestScreen(width: 2560, height: 1440, k: 2, coherence: true)
        XCTAssertEqual([s.width, s.height, s.scale], [5120, 2880, 200])
        vm.coherenceScale = 250
        XCTAssertEqual(vm.guestScreen(width: 2560, height: 1440, k: 2, coherence: true).scale, 250)
        XCTAssertEqual(vm.guestScreen(width: 1280, height: 800, k: 2, coherence: false).scale, 125)
    }
    func testChoiceSurvivesSavingAndOldFilesOpen() throws {
        var vm = machine()
        let old = try JSONEncoder().encode(vm)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("screenSize"))
        XCTAssertEqual(try JSONDecoder().decode(VMConfig.self, from: old).pauseAfter, 15)
        vm.screenSize = ScreenSize(width: 1920, height: 1080)
        vm.pauseAfter = 0
        XCTAssertEqual(try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(vm)), vm)
    }
    func testRestartAfterCrash() {
        XCTAssertTrue(Recovery.shouldRestart(status: 6, ran: 600, sinceLast: nil))
        XCTAssertFalse(Recovery.shouldRestart(status: 0, ran: 600, sinceLast: nil))    // выключили как обычно
        XCTAssertFalse(Recovery.shouldRestart(status: 6, ran: 5, sinceLast: nil))      // не запускается вовсе
        XCTAssertFalse(Recovery.shouldRestart(status: 6, ran: 600, sinceLast: 900))    // падает снова и снова
        XCTAssertTrue(Recovery.shouldRestart(status: 6, ran: 600, sinceLast: 1800))
    }
    func testPausesOnlyIdleWindows() {
        XCTAssertTrue(Idle.shouldPause(after: 15, idle: 900, cpu: [2, 5, 3]))
        XCTAssertFalse(Idle.shouldPause(after: 15, idle: 899, cpu: [2]))
        XCTAssertFalse(Idle.shouldPause(after: 0, idle: 9999, cpu: [2]))
        XCTAssertFalse(Idle.shouldPause(after: 15, idle: 9999, cpu: [60, 40, 70]))
        XCTAssertFalse(Idle.shouldPause(after: 15, idle: 9999, cpu: []))
    }
}
