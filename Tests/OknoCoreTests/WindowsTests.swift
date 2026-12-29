import XCTest
@testable import OknoCore

final class WindowsTests: XCTestCase {
    private let message: [String: Any] = ["t": "windows", "w": 2560, "h": 1440, "front": 77, "list": [
        [77, 1, 100, 200, 50, 60, 100, 200, 50, 60, ""],
        [5, 4, 0, 30, 2560, 1300, 0, 30, 2560, 1300, "1С"],
        [9, 2, -32000, -32000, 160, 30, -32000, -32000, 160, 30, "Свёрнуто"],
        [1, 2, 3]]]

    func testParse() throws {
        let d = try XCTUnwrap(GuestDesktop(message, frame: CGSize(width: 5120, height: 2880)))
        XCTAssertEqual(d.windows.map(\.id), [77, 5, 9])   // порядок сохраняется, битая запись пропускается
        XCTAssertEqual(d.front, 77)
        XCTAssertTrue(d.windows[0].popup)
        XCTAssertTrue(d.windows[1].maximized)
        XCTAssertTrue(d.windows[2].minimized)
        XCTAssertEqual(d.windows[0].rect, CGRect(x: 200, y: 400, width: 100, height: 120))
        XCTAssertNil(GuestDesktop(["list": [[Any]](), "w": 0, "h": 0], frame: .zero))
    }

    func testPlaceAndPointAgree() {
        let screen = CGRect(x: 100, y: -50, width: 2560, height: 1440), r = CGRect(x: 200, y: 400, width: 100, height: 120)
        let f = GuestDesktop.place(r, on: screen, k: 2)
        XCTAssertEqual(f, CGRect(x: 200, y: 1130, width: 50, height: 60))
        let full = CGSize(width: 5120, height: 2880)
        XCTAssertEqual(GuestDesktop.point(CGPoint(x: f.minX, y: f.maxY), on: screen, k: 2, frame: full), CGPoint(x: 200, y: 400))
        XCTAssertEqual(GuestDesktop.point(CGPoint(x: -5000, y: -5000), on: screen, k: 2, frame: full), CGPoint(x: 0, y: 2879))
    }
}
