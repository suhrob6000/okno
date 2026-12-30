import XCTest
@testable import OknoCore

final class FramePacerTests: XCTestCase {
    func testSingleFrameIsDrawnAtOnce() {
        var p = FramePacer()
        XCTAssertTrue(p.frame())
        XCTAssertEqual(p.tick(), .wait)
        XCTAssertTrue(p.frame(), "монитор обновился, следующий кадр снова не ждёт")
    }
    /// Гость рисует быстрее монитора: на одно обновление приходится ровно один показ.
    func testNeverFasterThanDisplay() {
        var p = FramePacer(), drawn = 0
        for _ in 0..<100 {
            for _ in 0..<4 where p.frame() { drawn += 1 }
            if p.tick() == .draw { drawn += 1 }
        }
        XCTAssertLessThanOrEqual(drawn, 101)
        XCTAssertGreaterThanOrEqual(drawn, 100)
    }
    func testLastFrameIsNeverLost() {
        var p = FramePacer()
        _ = p.frame()
        XCTAssertFalse(p.frame())
        XCTAssertEqual(p.tick(), .draw)
    }
    func testSleepsWithoutFrames() {
        var p = FramePacer()
        _ = p.frame()
        let steps = (0..<31).map { _ in p.tick() }
        XCTAssertEqual(steps.last, .sleep)
        XCTAssertFalse(steps.dropLast().contains(.sleep))
        XCTAssertTrue(p.frame())
    }
    /// Окно тянут: кадр показан вместе с новым размером, второй до обновления монитора лишний.
    func testDrawnWithNewSizeIsNotRepeated() {
        var p = FramePacer()
        p.drawn()
        XCTAssertFalse(p.frame())
        p.drawn()
        XCTAssertEqual(p.tick(), .wait)
        XCTAssertFalse(p.frame())
        XCTAssertEqual(p.tick(), .draw)
        for _ in 0..<12 { _ = p.tick() }
        XCTAssertTrue(p.frame())
    }
}
