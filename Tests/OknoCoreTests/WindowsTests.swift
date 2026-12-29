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

    func testVisibleParts() {
        let w = CGRect(x: 10, y: 10, width: 100, height: 80)
        XCTAssertEqual(GuestDesktop.visible(w, under: []), [w])
        XCTAssertEqual(GuestDesktop.visible(w, under: [CGRect(x: 0, y: 0, width: 500, height: 500)]), [])
        // Площадь видимого не зависит от того, как легли закрывающие окна, и части не накладываются.
        let covers = [CGRect(x: 50, y: 40, width: 20, height: 10), CGRect(x: 60, y: 45, width: 200, height: 10), CGRect(x: 0, y: 0, width: 5, height: 5)]
        let parts = GuestDesktop.visible(w, under: covers)
        XCTAssertEqual(parts.reduce(0) { $0 + $1.width * $1.height }, 8000 - 200 - 500 + 50)
        for (i, a) in parts.enumerated() { for b in parts[(i + 1)...] { XCTAssertTrue(a.intersection(b).isEmpty) } }
    }

    func testCovers() throws {
        let m: [String: Any] = ["w": 1000, "h": 1000, "front": 1, "list": [
            [1, 1, 0, 0, 50, 50, 0, 0, 50, 50, ""], [2, 2, 0, 0, 900, 900, 0, 0, 900, 900, "свёрнуто"],
            [3, 0, 40, 40, 100, 100, 40, 40, 100, 100, "а"], [4, 0, 500, 500, 10, 10, 500, 500, 10, 10, "б"]]]
        let covers = try XCTUnwrap(GuestDesktop(m, frame: CGSize(width: 1000, height: 1000))).covers
        XCTAssertEqual(covers[1], [])
        XCTAssertNil(covers[2])
        XCTAssertEqual(covers[3], [CGRect(x: 0, y: 0, width: 50, height: 50)])
        XCTAssertEqual(covers[4], [])
    }

    func testKeyboardLanguage() {
        XCTAssertEqual(["ru", "en-US", "zh-Hans", "PT_br"].map(KeyboardLanguage.short), ["ru", "en", "zh", "pt"])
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
