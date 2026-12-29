import XCTest
@testable import OknoCore

final class HotKeyTests: XCTestCase {
    func testMap() throws {
        var map = HotKeyMap()
        XCTAssertEqual(map[.show]?.title, "⌃⌥⌘W")
        map[.pause] = nil
        XCTAssertNil(map[.pause])
        // Занятое сочетание переходит к новому действию.
        map[.app1] = HotAction.show.standard
        XCTAssertNil(map[.show])
        let copy = try JSONDecoder().decode(HotKeyMap.self, from: JSONEncoder().encode(map))
        XCTAssertEqual(copy, map)
        XCTAssertNil(copy[.pause])
        XCTAssertNil(copy[.show])
        XCTAssertEqual(copy[.app2], HotAction.app2.standard)
        map.reset()
        XCTAssertEqual(map[.pause], HotAction.pause.standard)
    }
    func testAllowed() {
        XCTAssertFalse(HotKey(code: 0, modifiers: 512, label: "A").isAllowed)
        XCTAssertTrue(HotKey(code: 0, modifiers: 256, label: "A").isAllowed)
    }
}
