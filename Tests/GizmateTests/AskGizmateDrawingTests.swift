import AppKit
import XCTest

@testable import Gizmate

final class AskGizmateDrawingTests: XCTestCase {
    /// Solid-white square capture with a configurable screen mapping.
    private func makeWhiteCapture(
        pixelSide: Int,
        screenFrame: CGRect
    ) -> AskGizmateScreenCapture {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSide,
            pixelsHigh: pixelSide,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: pixelSide, height: pixelSide).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = bitmap.representation(using: .png, properties: [:])!
        return AskGizmateScreenCapture(
            image: ImageInput(data: png, mediaType: "image/png"),
            imagePixelSize: CGSize(width: pixelSide, height: pixelSide),
            screenFrame: screenFrame,
            visibleFrame: screenFrame
        )
    }

    private func decode(_ image: ImageInput) -> NSBitmapImageRep {
        NSBitmapImageRep(data: image.data)!
    }

    func testAnnotatedBurnsRedStrokeIntoImage() {
        let capture = makeWhiteCapture(
            pixelSide: 80,
            screenFrame: CGRect(x: 0, y: 0, width: 80, height: 80)
        )
        // Horizontal stroke through the vertical center of the screen.
        let stroke = [NSPoint(x: 10, y: 40), NSPoint(x: 70, y: 40)]

        let annotated = capture.annotated(with: [stroke])

        let bitmap = decode(annotated.image)
        // The center pixel sits on the stroke regardless of y-flip.
        let center = bitmap.colorAt(x: 40, y: 40)!
        XCTAssertGreaterThan(center.redComponent, 0.7, "stroke should be red")
        XCTAssertLessThan(center.greenComponent, 0.5, "stroke should be red")
        // A corner pixel stays white (JPEG artifacts allowed for).
        let corner = bitmap.colorAt(x: 3, y: 3)!
        XCTAssertGreaterThan(corner.redComponent, 0.85)
        XCTAssertGreaterThan(corner.greenComponent, 0.85)
        XCTAssertGreaterThan(corner.blueComponent, 0.85)
    }

    func testAnnotatedWithNoStrokesReturnsImageUntouched() {
        let capture = makeWhiteCapture(
            pixelSide: 40,
            screenFrame: CGRect(x: 0, y: 0, width: 40, height: 40)
        )
        let annotated = capture.annotated(with: [])
        XCTAssertEqual(annotated.image.data, capture.image.data)
        XCTAssertEqual(annotated.image.mediaType, capture.image.mediaType)
    }

    func testAnnotatedMapsScreenPointsToImagePixels() {
        // Screen region is 160 pt at origin (100, 200); image is only
        // 80 px — 0.5× scale plus offset, like a Retina capture downscaled
        // for vision.
        let capture = makeWhiteCapture(
            pixelSide: 80,
            screenFrame: CGRect(x: 100, y: 200, width: 160, height: 160)
        )
        // Horizontal stroke through the screen-space center → must land on
        // the image center after scale + offset mapping.
        let stroke = [NSPoint(x: 120, y: 280), NSPoint(x: 240, y: 280)]

        let bitmap = decode(capture.annotated(with: [stroke]).image)

        let center = bitmap.colorAt(x: 40, y: 40)!
        XCTAssertGreaterThan(center.redComponent, 0.7)
        XCTAssertLessThan(center.greenComponent, 0.5)
    }

    func testAnnotatedIgnoresSinglePointStrokes() {
        // A click without a drag produces a 1-point stroke; it must not mark
        // the image (stray clicks stay harmless).
        let capture = makeWhiteCapture(
            pixelSide: 40,
            screenFrame: CGRect(x: 0, y: 0, width: 40, height: 40)
        )
        let bitmap = decode(capture.annotated(with: [[NSPoint(x: 20, y: 20)]]).image)
        let center = bitmap.colorAt(x: 20, y: 20)!
        XCTAssertGreaterThan(center.greenComponent, 0.85, "single point must not draw")
    }

    func testAnnotatedPreservesVerticalOrientation() {
        // Stroke near the TOP of the screen (AppKit y-up: y=70 of 80) must
        // land near the TOP of the image. NSBitmapImageRep.colorAt(x:y:)
        // addresses pixels from the top-left, so image-top means small y.
        let capture = makeWhiteCapture(
            pixelSide: 80,
            screenFrame: CGRect(x: 0, y: 0, width: 80, height: 80)
        )
        let stroke = [NSPoint(x: 10, y: 70), NSPoint(x: 70, y: 70)]
        let bitmap = decode(capture.annotated(with: [stroke]).image)
        let top = bitmap.colorAt(x: 40, y: 10)!
        XCTAssertGreaterThan(top.redComponent, 0.7, "stroke must land near the image top")
        XCTAssertLessThan(top.greenComponent, 0.5)
        // The mirrored position — where a y-flip regression would draw — stays white.
        let bottom = bitmap.colorAt(x: 40, y: 70)!
        XCTAssertGreaterThan(bottom.greenComponent, 0.85, "y-flipped mapping would draw here")
        XCTAssertGreaterThan(bottom.redComponent, 0.85)
    }

    @MainActor
    func testUndoTargetWithNoStrokesPassesToTextField() {
        XCTAssertEqual(
            AskDrawingOverlayController.undoTarget(
                lastStrokeAt: nil,
                lastTextEditAt: Date(timeIntervalSinceReferenceDate: 100),
                textCanUndo: true
            ),
            .textField
        )
    }

    @MainActor
    func testUndoTargetPrefersStrokeWhenStrokeIsNewer() {
        XCTAssertEqual(
            AskDrawingOverlayController.undoTarget(
                lastStrokeAt: Date(timeIntervalSinceReferenceDate: 200),
                lastTextEditAt: Date(timeIntervalSinceReferenceDate: 100),
                textCanUndo: true
            ),
            .stroke
        )
    }

    @MainActor
    func testUndoTargetPrefersTextWhenEditIsNewerAndUndoable() {
        XCTAssertEqual(
            AskDrawingOverlayController.undoTarget(
                lastStrokeAt: Date(timeIntervalSinceReferenceDate: 100),
                lastTextEditAt: Date(timeIntervalSinceReferenceDate: 200),
                textCanUndo: true
            ),
            .textField
        )
    }

    @MainActor
    func testUndoTargetFallsBackToStrokeWhenTextUndoExhausted() {
        XCTAssertEqual(
            AskDrawingOverlayController.undoTarget(
                lastStrokeAt: Date(timeIntervalSinceReferenceDate: 100),
                lastTextEditAt: Date(timeIntervalSinceReferenceDate: 200),
                textCanUndo: false
            ),
            .stroke
        )
    }

    @MainActor
    func testUndoTargetWithStrokesAndNoTextEditsUndoesStroke() {
        XCTAssertEqual(
            AskDrawingOverlayController.undoTarget(
                lastStrokeAt: Date(timeIntervalSinceReferenceDate: 100),
                lastTextEditAt: nil,
                textCanUndo: false
            ),
            .stroke
        )
    }

    /// A screenshot tool keeps its pixels: a PNG capture comes back PNG.
    func testAnnotatedKeepsThePNGEncoding() {
        let capture = makeWhiteCapture(pixelSide: 40, screenFrame: CGRect(x: 0, y: 0, width: 40, height: 40))
        let marked = capture.annotated(with: [[NSPoint(x: 5, y: 5), NSPoint(x: 30, y: 30)]])
        XCTAssertEqual(marked.image.mediaType, "image/png")
        XCTAssertEqual(marked.image.data.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    /// `drawnScreenshot`: the frozen display cut to the area the person
    /// dragged. The screen frame sits at an offset origin at scale 2, the
    /// focus is off-centre and the stroke is on one side of its middle, so
    /// a flipped or unshifted mapping puts the red pixel somewhere else.
    func testCroppedToFocusMapsAStrokeAsymmetrically() {
        let capture = makeWhiteCapture(pixelSide: 160, screenFrame: CGRect(x: 100, y: 200, width: 80, height: 80))
        let focus = CGRect(x: 110, y: 205, width: 40, height: 30)
        // A horizontal stroke 5pt above the focus's bottom edge (y = 210).
        let marked = capture.annotated(with: [[NSPoint(x: 115, y: 210), NSPoint(x: 140, y: 210)]]).cropped(to: focus)
        let bitmap = decode(marked.image)
        XCTAssertEqual(bitmap.pixelsWide, 80)
        XCTAssertEqual(bitmap.pixelsHigh, 60)
        XCTAssertEqual(marked.screenFrame, focus)
        // In pixels (top-left origin): x 10..40 from the focus's left, and
        // 5pt above the bottom is row 60 - 10 = 50 from the top.
        XCTAssertGreaterThan(bitmap.colorAt(x: 40, y: 50)!.redComponent, 0.7, "the stroke")
        XCTAssertLessThan(bitmap.colorAt(x: 40, y: 50)!.greenComponent, 0.5, "red, not white")
        XCTAssertGreaterThan(bitmap.colorAt(x: 40, y: 10)!.greenComponent, 0.85, "its y-mirror is untouched white")
        XCTAssertGreaterThan(bitmap.colorAt(x: 70, y: 50)!.greenComponent, 0.85, "past the stroke's end is white")
        XCTAssertEqual(marked.image.mediaType, "image/png")
    }
}
