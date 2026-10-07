import AppKit
import Carbon.HIToolbox
import Foundation

/// The two halves of drawing as a gizmo's input and as its result: the user
/// marks up the screen before the run, and the model marks it up after.
///
/// Both overlays already existed for Ask. What is here is the part Ask never
/// needed — an input that ends on its own keystroke instead of a prompt field's
/// submit, and an annotation layer that stands alone instead of following a
/// panel's lifetime.
extension GizmateApp {
    /// Captures the screen, lets the user draw on it, and returns the marked-up
    /// image. nil means Esc: a gizmo the user walked away from is cancelled, not
    /// failed — the same contract `.screenshot` and `.ask` already use. Throws
    /// only for a capture that could not be taken at all, which is a real error
    /// worth reporting (usually missing Screen Recording permission).
    /// `areaFirst` is `drawnScreenshot`: the person drags an area before the
    /// pen, and the capture is cut to it. The frozen display is taken at its
    /// native pixels either way; a prompt gizmo's copy is fitted for vision
    /// when it is attached.
    @MainActor
    func captureDrawnScreen(areaFirst: Bool = false) async throws -> AskGizmateScreenCapture? {
        let capture = try await captureWholeScreen()

        let drawn = await drawOnOverlay(screenFrame: capture.screenFrame,
                                        hint: areaFirst ? "Mark it, then press ⏎" : "Mark what you mean, then press ⏎",
                                        areaFirst: areaFirst)
        guard let drawn else { return nil }
        guard !drawn.strokes.isEmpty || drawn.focus != nil else { return capture }
        // Compositing decodes and re-encodes the image; keep it off the main
        // actor exactly as Ask does.
        return await Task.detached(priority: .userInitiated) {
            let marked = drawn.strokes.isEmpty ? capture : capture.annotated(with: drawn.strokes)
            return drawn.focus.map { marked.cropped(to: $0) } ?? marked
        }.value
    }

    /// `image.markup`: the picture at `url` shown over the display under the
    /// pointer, at most its own size, and the same red pen; Return gives
    /// back the picture with the strokes in it, Esc or no stroke gives nil.
    /// The picture's frame is the capture's frame, so `annotated(with:)`
    /// maps the strokes onto its pixels exactly as it does onto a screen.
    @MainActor
    func markUpImage(at url: URL) async throws -> Data? {
        let data = try Data(contentsOf: url)
        guard let bitmap = NSBitmapImageRep(data: data), let picture = NSImage(data: data),
              bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
            throw GizmoPlatformError.execution("\(url.lastPathComponent) is not a picture this Mac can draw on.")
        }
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else {
            throw GizmoPlatformError.execution("There is no display to draw on.")
        }
        let room = screen.visibleFrame.insetBy(dx: 48, dy: 48)
        // A screenshot of this display comes back at the size it was taken.
        let natural = CGSize(width: CGFloat(bitmap.pixelsWide) / screen.backingScaleFactor,
                             height: CGFloat(bitmap.pixelsHigh) / screen.backingScaleFactor)
        let scale = min(1, room.width / natural.width, room.height / natural.height)
        let size = CGSize(width: natural.width * scale, height: natural.height * scale)
        let frame = CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        let source = AskGizmateScreenCapture(image: ImageInput(data: data, mediaType: isPNG ? "image/png" : "image/jpeg"),
                                             imagePixelSize: CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh),
                                             screenFrame: frame, visibleFrame: frame)
        guard let drawn = await drawOnOverlay(screenFrame: screen.frame, hint: "Draw on it, then press ⏎", backdrop: (picture, frame)),
              !drawn.strokes.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) { source.annotated(with: drawn.strokes).image.data }.value
    }

    /// The red pen over `screenFrame` until Return (the strokes and the
    /// dragged area, in global points) or Esc (nil).
    @MainActor
    private func drawOnOverlay(screenFrame: NSRect, hint: String, areaFirst: Bool = false,
                               backdrop: (image: NSImage, frame: NSRect)? = nil) async -> (strokes: [[NSPoint]], focus: NSRect?)? {
        await withCheckedContinuation { (cont: CheckedContinuation<(strokes: [[NSPoint]], focus: NSRect?)?, Never>) in
            var resumed = false
            // Closed before the replacement is built: the new canvas takes key
            // focus in its own init, and a stale one's teardown relinquishes it.
            gizmoDrawingOverlay?.close()
            let overlay = AskDrawingOverlayController(screenFrame: screenFrame, hint: hint, areaFirst: areaFirst, backdrop: backdrop) { [weak self] submitted in
                guard !resumed else { return }
                resumed = true
                // Read the strokes and the area before closing: `close()`
                // tears down the canvas that owns them.
                let drawn = submitted ? self?.gizmoDrawingOverlay.map { ($0.strokes, $0.focus) } : nil
                self?.gizmoDrawingOverlay?.close()
                self?.gizmoDrawingOverlay = nil
                cont.resume(returning: drawn)
            }
            gizmoDrawingOverlay = overlay
        }
    }

    /// The display under the pointer at its native pixels, Gizmate's own
    /// windows hidden from it: the `screen` acquisition, and what the pen
    /// draws over.
    @MainActor
    func captureWholeScreen() async throws -> AskGizmateScreenCapture {
        let sharingSnapshot = Self.hideAppWindowsFromScreenCapture()
        defer { Self.restoreAppWindowSharing(sharingSnapshot) }
        return try await ScreenshotCapture.captureActiveScreen(containing: NSEvent.mouseLocation, forVision: false)
    }

    /// A dragged region, as something a model can look at rather than a path it
    /// can only read aloud. `.screenshot` has always handed prompt gizmos the
    /// filename and called it an image input; this is what makes the picture
    /// actually arrive.
    ///
    /// The frame is the screen the drag happened on, not the region: it is only
    /// used to place `.annotate` shapes, and those belong on the screen rather
    /// than inside somebody's crop.
    /// The file a capture left on disk, as something a model can be shown.
    ///
    /// Media type comes off the extension rather than being assumed: a dragged
    /// region is written as PNG by `screencapture`, a frozen display too, and
    /// a capture Ask made for a model is JPEG.
    static func imageInput(for shot: ToolScreenshot) -> ImageInput? {
        guard let data = try? Data(contentsOf: shot.imageURL) else { return nil }
        let type = shot.imageURL.pathExtension.lowercased() == "png"
            ? "image/png"
            : "image/jpeg"
        return ImageInput(data: data, mediaType: type)
    }

    @MainActor
    static func captureForModel(_ shot: ToolScreenshot) -> AskGizmateScreenCapture? {
        guard let image = imageInput(for: shot),
              let rep = NSBitmapImageRep(data: image.data)
        else { return nil }
        let frame = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.frame
            ?? NSScreen.main?.frame
            ?? .zero
        return AskGizmateScreenCapture(
            image: image,
            imagePixelSize: CGSize(width: rep.pixelsWide, height: rep.pixelsHigh),
            screenFrame: frame,
            visibleFrame: frame
        )
    }

    /// Writes the capture where a script or a native action can reach it. Only
    /// prompt gizmos take the image itself; everything else has always been
    /// handed a path, and an agent's model never sees one at all.
    static func writeCaptureFile(_ capture: AskGizmateScreenCapture, prefix: String) throws -> ToolScreenshot {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "gizmate-\(prefix)-\(UUID().uuidString).\(capture.image.mediaType == "image/png" ? "png" : "jpg")", directoryHint: .notDirectory)
        try capture.image.data.write(to: url)
        return ToolScreenshot(imageURL: url, text: "")
    }

    /// Renders a `.annotate` gizmo's answer over the screen. Replaces whatever
    /// the last one drew, and clears when the model returned no usable shapes —
    /// which for this result mode means the run produced nothing, so say so
    /// rather than leaving the user staring at an unchanged screen.
    @MainActor
    func presentGizmoAnnotations(_ answer: String, screenFrame: NSRect, toolName: String) {
        let shapes = AskGizmateResponse.parse(answer).annotations.filter(\.isValid)
        guard !shapes.isEmpty else {
            closeGizmoAnnotations()
            ToastHUD.shared.show(text: "\(toolName) — nothing to draw")
            return
        }
        drawGizmoAnnotations(shapes, screenFrame: screenFrame)
    }

    /// Draws shapes over the screen they were placed on, replacing whatever
    /// the last gizmo drew there.
    @MainActor
    func drawGizmoAnnotations(_ shapes: [AskGizmateAnnotation], screenFrame: NSRect) {
        if let existing = gizmoAnnotationOverlay, existing.screenFrame == screenFrame {
            existing.show(shapes)
        } else {
            gizmoAnnotationOverlay?.close()
            let overlay = AskAnnotationOverlayController(screenFrame: screenFrame) { [weak self] in
                self?.gizmoAnnotationOverlay = nil
            }
            overlay.show(shapes)
            gizmoAnnotationOverlay = overlay
        }
    }

    @MainActor
    func closeGizmoAnnotations() {
        gizmoAnnotationOverlay?.close()
        gizmoAnnotationOverlay = nil
    }
}
