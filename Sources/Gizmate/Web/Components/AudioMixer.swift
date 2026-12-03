import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Per-app volume: an app's sound is tapped at the source (Core Audio process
/// taps, macOS 14.4+), muted there, and played on the output device with the
/// gain the person chose. No audio driver: the tap and a private aggregate
/// device are all it takes, and both go away when the app is back at 100%.
@MainActor
enum AudioMixer {
    /// `AppVolumeTap`s by pid; typed loosely because the type is macOS 14.4+ and this enum is not.
    private static var taps: [pid_t: AnyObject] = [:]

    /// The person's apps Core Audio knows, and any process making sound now,
    /// the ones making sound first. Agents that only hold a connection
    /// (Control Center, accessibility daemons) are left out.
    static func apps() -> [[String: Any]] {
        guard #available(macOS 14.4, *) else { return [] }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return objects.compactMap { object -> [String: Any]? in
            guard let pid = processPID(object), pid != me, let app = NSRunningApplication(processIdentifier: pid) else { return nil }
            let playing = (property(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0
            guard playing || app.activationPolicy == .regular else { return nil }
            return ["pid": Int(pid), "name": app.localizedName ?? "", "bundleID": app.bundleIdentifier ?? "",
                    "path": (app.bundleURL ?? app.executableURL)?.path ?? "",
                    "playing": playing, "volume": Double((taps[pid] as? AppVolumeTap)?.gain ?? 1)]
        }.sorted { ($0["playing"] as? Bool ?? false) && !($1["playing"] as? Bool ?? false) }
    }

    /// 1 is the app as it is; 0 silences it; up to 2 boosts it. The Core
    /// Audio work runs off the main thread: creating or tearing down a tap can
    /// wait on the HAL (and on macOS's audio-capture consent) for a long time.
    static func setVolume(_ gain: Float, pid: pid_t) async throws {
        guard #available(macOS 14.4, *) else { throw WebGizmo.Problem("audio.setAppVolume needs macOS 14.4 or later") }
        if abs(gain - 1) < 0.005 {
            if let tap = taps.removeValue(forKey: pid) as? AppVolumeTap { await Task.detached { tap.stop() }.value }
            return
        }
        if let tap = taps[pid] as? AppVolumeTap { tap.gain = gain; return }
        guard let object = processObject(pid) else { throw WebGizmo.Problem("audio.setAppVolume: that app has not played any sound yet") }
        taps[pid] = try await Task.detached { try AppVolumeTap(process: object, gain: gain) }.value
    }

    /// The output device changed: every tap is rebuilt onto the new one.
    static func outputChanged() {
        guard #available(macOS 14.4, *) else { return }
        for (pid, tap) in taps.compactMapValues({ $0 as? AppVolumeTap }) {
            let gain = tap.gain, object = processObject(pid)
            taps[pid] = nil
            Task {
                await Task.detached { tap.stop() }.value
                guard let object, let rebuilt = try? await Task.detached(operation: { try AppVolumeTap(process: object, gain: gain) }).value else { return }
                taps[pid] = rebuilt
            }
        }
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func processPID(_ object: AudioObjectID) -> pid_t? {
        property(object, kAudioProcessPropertyPID, pid_t(0)).flatMap { $0 > 0 ? $0 : nil }
    }

    private static func processObject(_ pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid = pid, object = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}

/// One app's sound, tapped and replayed at a gain.
@available(macOS 14.4, *)
final class AppVolumeTap: @unchecked Sendable {
    /// Read on the audio thread every buffer; a Float write is atomic on arm64.
    nonisolated(unsafe) var gain: Float
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?

    init(process: AudioObjectID, gain: Float) throws {
        self.gain = gain
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        description.name = "Gizmate app volume"
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
            throw WebGizmo.Problem("audio.setAppVolume: macOS refused to tap that app's sound (allow Gizmate in Privacy & Security › Audio Recording)")
        }
        guard let output = CoreAudioDevice.defaultDevice(kind: "output")?.uid, !output.isEmpty else { stop(); throw WebGizmo.Problem("audio.setAppVolume: no output device") }
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Gizmate app volume",
            kAudioAggregateDeviceUIDKey: "gizmate-volume-\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate) == noErr else { stop(); throw WebGizmo.Problem("audio.setAppVolume: could not route the sound") }
        let created = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { [unowned self] _, input, _, output, _ in
            Self.mix(input, into: output, gain: self.gain)
        }
        guard created == noErr, AudioDeviceStart(aggregate, proc) == noErr else { stop(); throw WebGizmo.Problem("audio.setAppVolume: could not start the sound") }
    }

    /// The tap's samples, scaled, into the device's buffers, whichever of them
    /// are interleaved; above 1 the result is clipped rather than wrapped.
    private static func mix(_ input: UnsafePointer<AudioBufferList>, into output: UnsafeMutablePointer<AudioBufferList>, gain: Float) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        var source: [UnsafePointer<Float>] = [], sourceStride: [Int] = [], frames = Int.max
        for buffer in inputs {
            guard let data = buffer.mData else { continue }
            let channels = Int(max(1, buffer.mNumberChannels))
            frames = min(frames, Int(buffer.mDataByteSize) / (4 * channels))
            for channel in 0..<channels {
                source.append(data.assumingMemoryBound(to: Float.self).advanced(by: channel))
                sourceStride.append(channels)
            }
        }
        for buffer in outputs {
            guard let data = buffer.mData else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
        }
        guard !source.isEmpty, frames != .max else { return }
        var channel = 0
        for buffer in outputs {
            guard let data = buffer.mData else { continue }
            let channels = Int(max(1, buffer.mNumberChannels))
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * channels))
            let target = data.assumingMemoryBound(to: Float.self)
            for c in 0..<channels {
                let from = channel % source.count, step = sourceStride[from]
                for frame in 0..<count { target[frame * channels + c] = max(-1, min(1, source[from][frame * step] * gain)) }
                channel += 1
            }
        }
    }

    func stop() {
        if let proc {
            AudioDeviceStop(aggregate, proc)
            AudioDeviceDestroyIOProcID(aggregate, proc)
        }
        proc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }
}
