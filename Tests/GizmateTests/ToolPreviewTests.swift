@testable import Gizmate
import AppKit
import XCTest

/// The Tools page reads previews off the main thread, scaled to the size it shows them.
final class ToolPreviewTests: XCTestCase {
    private func png(width: Int, height: Int, split: Bool) throws -> URL {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.13, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        if split { NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width / 2, height: height).fill() }
        NSGraphicsContext.restoreGraphicsState()
        let url = FileManager.default.temporaryDirectory.appending(path: "preview-\(UUID().uuidString).png")
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    func testATallPreviewIsDecodedAtTheCardsHeight() throws {
        let image = try XCTUnwrap(PreviewCache.thumbnail(try png(width: 840, height: 1000, split: true), fitting: CGSize(width: 560, height: 240)))
        XCTAssertLessThanOrEqual(image.height, 240)
        XCTAssertGreaterThanOrEqual(image.height, 238)
        XCTAssertFalse(PreviewCache.isFlat(image))
    }

    func testAPageThatDrewNothingIsFlat() throws {
        let image = try XCTUnwrap(PreviewCache.thumbnail(try png(width: 420, height: 300, split: false), fitting: CGSize(width: 560, height: 240)))
        XCTAssertTrue(PreviewCache.isFlat(image))
    }
}
