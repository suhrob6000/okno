import XCTest
@testable import OknoCore

final class CoherenceAreaTests: XCTestCase {
    // Главный 2560×1440, справа ниже второй 1920×1080.
    let main = CoherenceArea.Screen(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), visible: CGRect(x: 0, y: 80, width: 2560, height: 1330))
    let second = CoherenceArea.Screen(frame: CGRect(x: 2560, y: -200, width: 1920, height: 1080), visible: CGRect(x: 2560, y: -200, width: 1920, height: 1055))

    func testOneScreen() {
        for area in [CoherenceArea(screens: [main], main: main, k: 1), CoherenceArea(screens: [main, second], main: main, k: 1, all: false)] {
            XCTAssertEqual(area.frame, main.frame)
            XCTAssertEqual(area.insets(k: 1), [0, 30, 0, 80])
            XCTAssertEqual(area.zones(k: 1), [])
        }
    }
    func testTwoScreens() {
        let area = CoherenceArea(screens: [second, main], main: main, k: 1)
        XCTAssertEqual(area.frame, CGRect(x: 0, y: -200, width: 4480, height: 1640))
        XCTAssertEqual(area.insets(k: 1), [0, 30, 1920, 280])
        XCTAssertEqual(area.zones(k: 1), [[0, 30, 2560, 1330], [2560, 585, 1920, 1055]])
    }
    func testTooBig() {
        // Два 5K с полной точностью видеокарте не по силам.
        let wide = CoherenceArea.Screen(frame: CGRect(x: 2560, y: 0, width: 5120, height: 2880), visible: CGRect(x: 2560, y: 0, width: 5120, height: 2880))
        XCTAssertEqual(CoherenceArea(screens: [main, wide], main: main, k: 2).frame, main.frame)
    }
}
