import AppKit
import AVFoundation
import ScreenCaptureKit

/// `gizmate.recorder`: a screen, a window or an area recorded to a movie,
/// with the Mac's own sound and the microphone as tracks of their own.
enum RecorderComponent: WebGizmoComponent {
    static let namespace = "recorder"

    static let js = """
        recorder: {
          start: (options = {}) => post('recorder.start', options),
          stop: (options = {}) => post('recorder.stop', options),
          status: () => post('recorder.status'),
        },
    """

    static let docs = """
    // Screen recording (Screen Recording permission; macOS 15+)
    recorder.start({display?: id | 'pointer', window?: id, area?: {x, y, width, height}, systemAudio?, microphone?, cursor?, fps?}?)
        // default: the screen under the pointer, the Mac's sound on, the microphone off, 30 fps;
        // window: an id from windows.list(); area: points from the top-left of the main display (from a screenshot('area') rect or windows)
        // audioOnly: true records only sound (the Mac's, the microphone's or both) and stop() gives an .m4a of them mixed
    recorder.stop({mp4?}?): Promise<{path, seconds}>   // a .mov with video, the Mac's sound and the microphone as separate tracks; move it
        // where it belongs. mp4: true gives one .mp4 with the sound mixed into one track, which a browser, Drive or a chat plays whole
    recorder.status(): Promise<{recording, seconds}>
    """

    /// The movie as one .mp4 beside it, its sound tracks mixed into one (an export mixes them); the .mov goes.
    static func mp4(of movie: URL) async throws -> URL {
        let asset = AVURLAsset(url: movie)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw WebGizmo.Problem("recorder.stop: the recording could not be made an MP4")
        }
        let out = movie.deletingPathExtension().appendingPathExtension("mp4")
        session.outputURL = out
        session.outputFileType = .mp4
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in session.exportAsynchronously { done.resume() } }
        guard session.status == .completed else {
            throw WebGizmo.Problem("recorder.stop: making the MP4 failed: \(session.error?.localizedDescription ?? "unknown")")
        }
        try? FileManager.default.removeItem(at: movie)
        return out
    }

    /// The sound tracks of a recording, mixed into an .m4a beside it; the movie goes.
    static func sound(of movie: URL) async throws -> URL {
        let asset = AVURLAsset(url: movie)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw WebGizmo.Problem("recorder.stop: the recording has no sound to keep")
        }
        let out = movie.deletingPathExtension().appendingPathExtension("m4a")
        session.outputURL = out
        session.outputFileType = .m4a
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in session.exportAsynchronously { done.resume() } }
        guard session.status == .completed else {
            throw WebGizmo.Problem("recorder.stop: keeping the sound failed: \(session.error?.localizedDescription ?? "unknown")")
        }
        try? FileManager.default.removeItem(at: movie)
        return out
    }

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard #available(macOS 15.0, *) else { throw WebGizmo.Problem("recorder: screen recording with sound needs macOS 15 or later") }
        switch call.name {
        case "start":
            guard call.acts("start recording the screen") else { return true }
            if call.instance.recorder != nil { throw WebGizmo.Problem("recorder.start: already recording; stop() first") }
            let recorder = ScreenRecorder()
            try await recorder.start(call.args)
            call.instance.recorder = recorder
            return true
        case "stop":
            guard let recorder = call.instance.recorder as? ScreenRecorder else { throw WebGizmo.Problem("recorder.stop: nothing is recording") }
            call.instance.recorder = nil
            let (url, seconds) = try await recorder.stop()
            if !recorder.audioOnly, call.bool("mp4") == true { return ["path": try await Self.mp4(of: url).path, "seconds": seconds] }
            guard recorder.audioOnly else { return ["path": url.path, "seconds": seconds] }
            return ["path": try await Self.sound(of: url).path, "seconds": seconds]
        case "status":
            let recorder = call.instance.recorder as? ScreenRecorder
            return ["recording": recorder != nil, "seconds": recorder.map { Date().timeIntervalSince($0.started) } ?? 0]
        default:
            throw call.unknown()
        }
    }
}

@available(macOS 15.0, *)
final class ScreenRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private(set) var audioOnly = false
    private var finished: CheckedContinuation<Void, Error>?
    private(set) var started = Date()
    let url = FileManager.default.temporaryDirectory.appending(path: "gizmate-recording-\(UUID().uuidString).mov")

    @MainActor
    func start(_ args: [String: Any]) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = args["cursor"] as? Bool ?? true
        configuration.capturesAudio = args["systemAudio"] as? Bool ?? true
        configuration.excludesCurrentProcessAudio = true
        configuration.captureMicrophone = args["microphone"] as? Bool ?? false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale((args["fps"] as? NSNumber)?.int32Value ?? 30))
        let filter: SCContentFilter
        if let windowID = (args["window"] as? NSNumber)?.uint32Value {
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else { throw WebGizmo.Problem("recorder.start: no window \(windowID) on screen") }
            filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            configuration.width = Int(window.frame.width * scale)
            configuration.height = Int(window.frame.height * scale)
        } else {
            let wanted = (args["display"] as? NSNumber)?.uint32Value
            // An area is on the display that holds it, not the one under the pointer: with a second screen the
            // pointer's display put the area outside its bounds, and ScreenCaptureKit refused it (-3812).
            let areaDisplay: CGDirectDisplayID? = (args["area"] as? [String: Any]).flatMap { area in
                guard let x = (area["x"] as? NSNumber)?.doubleValue, let y = (area["y"] as? NSNumber)?.doubleValue,
                      let w = (area["width"] as? NSNumber)?.doubleValue, let h = (area["height"] as? NSNumber)?.doubleValue else { return nil }
                let center = CGPoint(x: x + w / 2, y: y + h / 2)
                return content.displays.first { CGDisplayBounds($0.displayID).contains(center) }?.displayID
            }
            let pointer = areaDisplay ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.displayID
            guard let display = content.displays.first(where: { $0.displayID == (wanted ?? pointer ?? CGMainDisplayID()) }) ?? content.displays.first else {
                throw WebGizmo.Problem("recorder.start: ScreenCaptureKit lists \(content.displays.count) displays and none is \(wanted ?? pointer ?? 0); allow Gizmate in Privacy & Security › Screen & System Audio Recording")
            }
            filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
            let scale = NSScreen.screens.first { $0.displayID == display.displayID }?.backingScaleFactor ?? 2
            var size = CGSize(width: display.width, height: display.height)
            if let area = args["area"] as? [String: Any], let x = (area["x"] as? NSNumber)?.doubleValue, let y = (area["y"] as? NSNumber)?.doubleValue,
               let w = (area["width"] as? NSNumber)?.doubleValue, let h = (area["height"] as? NSNumber)?.doubleValue {
                // The area arrives in top-left points of the whole desktop, as CGDisplayBounds
                // measures; the stream wants it inside its display.
                let bounds = CGDisplayBounds(display.displayID)
                configuration.sourceRect = CGRect(x: x - bounds.minX, y: y - bounds.minY, width: w, height: h)
                size = CGSize(width: w, height: h)
            }
            configuration.width = Int(size.width * scale)
            configuration.height = Int(size.height * scale)
        }
        // ponytail: sound alone still rides on a 64-pixel, one-frame-a-second video, dropped at stop (2 pixels
        // records no sound at all); an
        // SCStream audio output written with AVAssetWriter would skip the video if this ever costs too much.
        if args["audioOnly"] as? Bool == true {
            audioOnly = true
            configuration.width = 64
            configuration.height = 64
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        }
        let output = SCRecordingOutputConfiguration()
        output.outputURL = url
        output.outputFileType = .mov
        output.videoCodecType = .h264
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: self))
        try await stream.startCapture()
        self.stream = stream
        started = Date()
    }

    func stop() async throws -> (URL, Double) {
        let seconds = Date().timeIntervalSince(started)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            finished = continuation
            Task { try? await stream?.stopCapture() }
        }
        return (url, (seconds * 10).rounded() / 10)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        finished?.resume()
        finished = nil
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        finished?.resume(throwing: error)
        finished = nil
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        finished?.resume(throwing: error)
        finished = nil
    }
}
