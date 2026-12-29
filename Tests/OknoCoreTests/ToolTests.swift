import AppKit
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import Okno

final class ToolTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func picture(_ name: String, _ w: Int, _ h: Int, text: String = "") throws -> URL {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        (text as NSString).draw(at: NSPoint(x: 40, y: h / 2), withAttributes: [.font: NSFont.systemFont(ofSize: 60)])
        NSGraphicsContext.restoreGraphicsState()
        let url = folder.appendingPathComponent(name)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    func testShrinksPicture() throws {
        let made = try ToolBox.convert(picture("a.png", 4000, 1000), to: .jpeg, limit: 1920)
        XCTAssertEqual(made.lastPathComponent, "a 1920.jpeg")
        XCTAssertEqual(NSImageRep(contentsOf: made)?.pixelsWide, 1920)
        let small = try ToolBox.convert(picture("b.png", 300, 200), to: .jpeg, limit: 1920)
        XCTAssertEqual(NSImageRep(contentsOf: small)?.pixelsWide, 300)
    }

    func testRecognizesRussianText() throws {
        XCTAssertTrue(try ToolBox.text(in: picture("t.png", 1000, 300, text: "Привет, Windows")).contains("Привет"))
    }

    @MainActor func testPDFAndZipRoundTrip() async throws {
        let box = ToolBox()
        _ = try await box.imagesToPDF([picture("1.png", 100, 100), picture("2.png", 100, 100)])
        let pdf = try XCTUnwrap(box.result)
        _ = try await box.mergePDF([pdf, pdf])
        XCTAssertEqual(PDFDocument(url: try XCTUnwrap(box.result))?.pageCount, 4)
        _ = try await box.zip([pdf, folder.appendingPathComponent("1.png")])
        _ = try await box.unzip([try XCTUnwrap(box.result)])
        let out = try XCTUnwrap(box.result)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted(), ["1.pdf", "1.png"])
    }

    func testFindsOnlyRealDuplicates() throws {
        for (name, text) in [("a", "same"), ("b", "same"), ("c", "diff")] { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        let groups = ToolBox.duplicates(in: folder)
        XCTAssertEqual(groups.map { Set($0.map(\.url.lastPathComponent)) }, [["a", "b"]])
    }

    @MainActor func testQRCodeReadsBack() throws {
        let image = try XCTUnwrap(ToolBox.qr("https://example.com"))
        let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)?.features(in: CIImage(cgImage: image).transformed(by: .init(translationX: 50, y: 50)).composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 700, height: 700))))
        XCTAssertEqual((found?.first as? CIQRCodeFeature)?.messageString, "https://example.com")
    }
}
