import AppKit
import XCTest
@testable import Okno
@testable import OknoCore

final class BridgeTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            for f in FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
            }
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func testClipboardHTMLRoundTrip() throws {
        let page = "<html><head><style>td{color:red}</style></head><body lang=ru><table><tr><td>Итого</td><td>1 200,50</td></tr></table></body></html>"
        let raw = try XCTUnwrap(ClipboardHTML.windows(fromPage: page))
        let text = String(decoding: raw, as: UTF8.self)
        func offset(_ name: String) throws -> Int { Int(try XCTUnwrap(text.components(separatedBy: name + ":").last).prefix(10))! }
        XCTAssertEqual(String(decoding: raw[try offset("StartFragment")..<(try offset("EndFragment"))], as: UTF8.self),
                       "<table><tr><td>Итого</td><td>1 200,50</td></tr></table>")
        XCTAssertTrue(raw[try offset("StartHTML")...].starts(with: Data("<html>".utf8)))
        XCTAssertEqual(try offset("EndHTML"), raw.count)
        let back = String(decoding: try XCTUnwrap(ClipboardHTML.page(fromWindows: raw + Data([0, 0, 7]))), as: UTF8.self)
        XCTAssertTrue(back.contains("<td>Итого</td>") && back.contains("color:red") && back.hasPrefix("<meta charset"))
        XCTAssertFalse(back.contains("StartHTML"))
        // Фрагмент без страницы, готовые метки, мусор.
        XCTAssertTrue(String(decoding: try XCTUnwrap(ClipboardHTML.windows(fromPage: "<b>x</b>")), as: UTF8.self).contains("<!--StartFragment--><b>x</b><!--EndFragment-->"))
        let only = "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:000081\r\nEndFragment:000089\r\n"
        XCTAssertEqual(only.utf8.count, 81)
        XCTAssertEqual(ClipboardHTML.page(fromWindows: Data((only + "<b>я</b>").utf8)).map { String(decoding: $0, as: UTF8.self) }, "<meta charset=\"utf-8\"><b>я</b")
        XCTAssertNil(ClipboardHTML.page(fromWindows: Data("<b>x</b>".utf8)))
        XCTAssertNil(ClipboardHTML.page(fromWindows: Data("Version:0.9\r\nStartHTML:5\r\nEndHTML:99999\r\n<b>".utf8)))
        XCTAssertNil(ClipboardHTML.windows(fromPage: String(repeating: "x", count: ClipboardHTML.limit)))
    }

    /// Своя доска, а не общая: буфер человека не трогаем.
    func testPasteboardCarriesFormatting() throws {
        let board = NSPasteboard(name: .init("okno-test-\(UUID())"))
        defer { board.releaseGlobally() }
        let html = ClipboardHTML.windows(fromPage: "<table><tr><td>Ж</td></tr></table>")
        board.put(text: "Ж\r\n", html: html, rtf: Data("{\\rtf1 x}\0".utf8))
        XCTAssertEqual(board.string(forType: .string), "Ж\n")
        XCTAssertEqual(board.data(forType: .rtf), Data("{\\rtf1 x}".utf8))
        XCTAssertTrue(try XCTUnwrap(NSAttributedString(html: try XCTUnwrap(board.data(forType: .html)), documentAttributes: nil)).string.contains("Ж"))
        XCTAssertEqual(Set(board.rich.keys), ["html", "rtf"])
        board.put(text: "просто", html: nil, rtf: Data("мусор".utf8))
        XCTAssertTrue(board.rich.isEmpty)
    }

    func testOldSettingsKeepMeaning() throws {
        var vm = VMConfig(name: "x", cpus: 2, memoryGB: 4, diskGB: 64, windowsISO: nil, driversISO: nil)
        XCTAssertEqual(vm.clipboardMode, .both)
        vm.clipboard = false
        XCTAssertEqual(vm.clipboardMode, .off)
        vm.clipboardMode = .toMac
        XCTAssertTrue(vm.clipboard && vm.clipboardMode.fromGuest && !vm.clipboardMode.fromMac)
        XCTAssertEqual(vm[opener: .tables], .auto)
        XCTAssertEqual(vm[opener: .pdf], .windows)
        vm[opener: .tables] = .app("/Applications/Microsoft Excel.app")
        vm = try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(vm))
        XCTAssertEqual(vm[opener: .tables], .app("/Applications/Microsoft Excel.app"))
        XCTAssertTrue((vm.handlers["mac"] as? [String])?.contains("xlsx") == true)
        XCTAssertTrue((vm.handlers["auto"] as? [String])?.contains("docx") == true)
        // Ссылки: только по разрешению и только веб-адреса.
        XCTAssertNil(vm.link("https://example.com"))
        vm[opener: .links] = .mac
        XCTAssertNotNil(vm.link("https://example.com/a?b=1"))
        for bad in ["file:///etc/passwd", "okno://launch/1", "https:", "javascript:alert(1)", "https://a/" + String(repeating: "x", count: 9000)] { XCTAssertNil(vm.link(bad), bad) }
    }

    func testSaveIsNoticedOnceAndOnlyWhenFinished() throws {
        let folder = try temp(), file = folder.appendingPathComponent("отчёт.xlsx")
        try Data("1".utf8).write(to: file)
        var watch = SaveWatch(file)
        XCTAssertFalse(watch.poll())
        // Чужой файл рядом и временное отсутствие своего — не сохранение.
        try Data("x".utf8).write(to: folder.appendingPathComponent("~$отчёт.xlsx"))
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("old"))
        XCTAssertFalse(watch.poll()); XCTAssertFalse(watch.poll())
        // Excel кладёт на место новый файл; пока он растёт, ждём.
        try Data("12".utf8).write(to: file); XCTAssertFalse(watch.poll())
        try Data("123".utf8).write(to: file); XCTAssertFalse(watch.poll())
        XCTAssertTrue(watch.poll())
        watch.accept()
        XCTAssertFalse(watch.poll()); XCTAssertFalse(watch.poll()); XCTAssertFalse(watch.hasChanges)
        // Ссылка вместо файла в Windows не уходит.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "/etc/passwd")
        XCTAssertFalse(watch.poll()); XCTAssertFalse(watch.poll())
        XCTAssertThrowsError(try SavedVersion(file, exchange: folder))
    }

    @MainActor func testDocumentReturnsToWindows() async throws {
        let base = try temp(), exchange = base.appendingPathComponent("ex"), root = base.appendingPathComponent("copies")
        try FileManager.default.createDirectory(at: exchange.appendingPathComponent("in"), withIntermediateDirectories: true)
        let incoming = exchange.appendingPathComponent("in/a.xlsx")
        try Data("было".utf8).write(to: incoming)
        var asked: [[String: Any]] = [], told: [String] = [], online = false
        let bridge = DocumentBridge(exchange: exchange, ask: { if online { asked.append($0) }; return online }, tell: { told.append($0) })
        let copy = try bridge.adopt(incoming, id: "doc", in: root)
        XCTAssertTrue(FileManager.default.isWritableFile(atPath: copy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: exchange.appendingPathComponent("in").path))
        func settle(_ count: Int = 0) async throws {
            for i in 0..<40 where i < 3 || asked.count < count { bridge.poll(); try await Task.sleep(for: .milliseconds(150)) }
        }
        // Пока агента нет, правка не теряется и уходит потом.
        try Data("стало".utf8).write(to: copy, options: .atomic)
        try await settle()
        XCTAssertTrue(asked.isEmpty && told.isEmpty)
        online = true
        try await settle(1)
        XCTAssertEqual(asked.count, 1)
        let drop = try XCTUnwrap(asked[0]["drop"] as? String)
        XCTAssertEqual(try String(contentsOf: exchange.appendingPathComponent("\(drop)/data"), encoding: .utf8), "стало")
        XCTAssertFalse(asked[0].values.contains { "\($0)".contains("/") })   // путей Mac в сообщении нет
        bridge.handle(["id": "doc", "drop": "чужой", "state": "saved"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: exchange.appendingPathComponent(drop).path))
        bridge.handle(["id": "doc", "drop": drop, "state": "saved"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: exchange.appendingPathComponent(drop).path))
        // То же содержимое второй раз не отправляем.
        try Data("стало".utf8).write(to: copy, options: .atomic)
        try await settle()
        XCTAssertEqual(asked.count, 1)
        // Конфликт: говорим, где лежат правки.
        try Data("ещё".utf8).write(to: copy, options: .atomic)
        try await settle(2)
        XCTAssertEqual(asked.count, 2)
        bridge.handle(["id": "doc", "drop": try XCTUnwrap(asked[1]["drop"] as? String), "state": "copy", "reason": "changed", "text": "C:\\a (с Mac).xlsx"])
        XCTAssertTrue(told.last?.contains("C:\\a (с Mac).xlsx") == true)
        // Windows выключили: копия закрыта от записи, несохранённое названо.
        try Data("поздно".utf8).write(to: copy, options: .atomic)
        bridge.end()
        XCTAssertEqual(told.count, 2)
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: copy.path))
    }

    @MainActor func testOldAgentGetsReadOnlyCopy() throws {
        let base = try temp(), file = base.appendingPathComponent("b.xls")
        try Data([1]).write(to: file)
        let bridge = DocumentBridge(exchange: base, ask: { _ in true }, tell: { _ in })
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: try bridge.adopt(file, id: nil, in: base.appendingPathComponent("c")).path))
    }
}
