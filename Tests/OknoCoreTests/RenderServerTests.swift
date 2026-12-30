import XCTest
@testable import OknoCore

final class RenderServerTests: XCTestCase {
    private typealias State = RenderServerWatch.State
    private let fine = State(running: true, desktop: true), noDesktop = State(running: true, desktop: false), dead = State(running: false, desktop: false)

    func testMainProcessLossIsReportedOnce() {
        var w = RenderServerWatch()
        XCTAssertNil(w.check(dead), "ещё не запустился")
        XCTAssertNil(w.check(fine))
        XCTAssertEqual(w.check(dead), .everything)
        XCTAssertNil(w.check(dead))
    }
    func testDesktopLossWaitsForWindows() {
        var w = RenderServerWatch()
        XCTAssertNil(w.check(noDesktop), "рабочий стол ещё не появился")
        XCTAssertNil(w.check(noDesktop))
        XCTAssertNil(w.check(fine))
        XCTAssertNil(w.check(noDesktop))
        XCTAssertNil(w.check(fine), "Windows справилась сама")
        XCTAssertNil(w.check(noDesktop))
        XCTAssertEqual(w.check(noDesktop), .desktop)
        XCTAssertNil(w.check(noDesktop))
    }
    func testReadsProcesses() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 30; :", "render-server", "--name", "dwm.exe"]
        try p.run()
        defer { p.terminate() }
        XCTAssertTrue(RenderServerWatch.children(of: getpid()).contains(p.processIdentifier))
        // Сразу после запуска система ещё может не отдать параметры.
        for _ in 0..<50 where RenderServerWatch.arguments(p.processIdentifier).count < 6 { usleep(20_000) }
        XCTAssertEqual(RenderServerWatch.arguments(p.processIdentifier), ["/bin/sh", "-c", "sleep 30; :", "render-server", "--name", "dwm.exe"])
        XCTAssertEqual(RenderServerWatch.arguments(-1), [])
    }
}
