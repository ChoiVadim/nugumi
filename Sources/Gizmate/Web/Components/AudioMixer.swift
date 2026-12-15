import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// The app a process works for: a browser's or an Electron app's audio helper,
/// a web view's GPU process. Private, but the only way to tell (Activity Monitor uses it).
@_silgen_name("responsibility_get_pid_responsible_for_pid")
private func responsiblePID(_ pid: pid_t) -> pid_t

/// Per-app volume and output: an app's sound is tapped at the source (Core Audio
/// process taps, macOS 14.4+), muted there, and played with the gain the person
/// chose on the device they chose for it, or the Mac's output. No audio driver:
/// the tap and a private aggregate device are all it takes, and both go away
/// when the app is back at 100% on the Mac's output.
@MainActor
enum AudioMixer {
    /// The volume the person chose for each app, kept while the app has no sound process
    /// (a browser between helpers) so the next one is tapped too.
    private static var gains: [pid_t: Float] = [:]
    /// The output device (uid) each app plays on instead of the Mac's, kept like `gains`.
    private static var outputs: [pid_t: String] = [:]
    /// Every app with a gain or a device of its own.
    private static var managed: Set<pid_t> { Set(gains.keys).union(outputs.keys) }
    /// `AppVolumeTap`s by pid; typed loosely because the type is macOS 14.4+ and this enum is not.
    private static var taps: [pid_t: AnyObject] = [:]
    private static var settling: Set<pid_t> = [], unsettled: Set<pid_t> = []

    /// The person's apps Core Audio knows, and any app making sound now, the
    /// ones making sound first. A helper's sound counts as its app's. Agents that
    /// only hold a connection (Control Center, accessibility daemons) are left out.
    static func apps() -> [[String: Any]] {
        guard #available(macOS 14.4, *) else { return [] }
        let me = owner(ProcessInfo.processInfo.processIdentifier)
        var playing: [pid_t: Bool] = [:]
        for object in processObjects() {
            guard let pid = processPID(object) else { continue }
            let app = owner(pid), on = (property(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0
            if app != me { playing[app] = (playing[app] ?? false) || on }
        }
        return playing.compactMap { pid, playing -> [String: Any]? in
            guard let app = NSRunningApplication(processIdentifier: pid), playing || app.activationPolicy == .regular else { return nil }
            return ["pid": Int(pid), "name": app.localizedName ?? "", "bundleID": app.bundleIdentifier ?? "",
                    "path": (app.bundleURL ?? app.executableURL)?.path ?? "",
                    "playing": playing, "volume": Double(gains[pid] ?? 1), "output": outputs[pid] as Any? ?? NSNull()]
        }.sorted { a, b in
            let pa = a["playing"] as? Bool ?? false, pb = b["playing"] as? Bool ?? false
            return pa != pb ? pa : (a["name"] as? String ?? "").localizedStandardCompare(b["name"] as? String ?? "") == .orderedAscending
        }
    }

    /// 1 is the app as it is; 0 silences it; up to 2 boosts it.
    static func setVolume(_ gain: Float, pid: pid_t) async throws {
        guard #available(macOS 14.4, *) else { throw WebGizmo.Problem("audio.setAppVolume needs macOS 14.4 or later") }
        if abs(gain - 1) < 0.005 {
            gains[pid] = nil
        } else {
            guard gains[pid] != nil || !processObjects(of: pid).isEmpty else { throw WebGizmo.Problem("audio.setAppVolume: that app has not played any sound yet") }
            gains[pid] = gain
            watchProcesses()
        }
        try await settle(pid)
    }

    /// The device an app plays on: a device's uid, or nil for the Mac's output again.
    static func setOutput(_ uid: String?, pid: pid_t) async throws {
        guard #available(macOS 14.4, *) else { throw WebGizmo.Problem("audio.setAppOutput needs macOS 14.4 or later") }
        if let uid {
            guard outputs[pid] != nil || !processObjects(of: pid).isEmpty else { throw WebGizmo.Problem("audio.setAppOutput: that app has not played any sound yet") }
            outputs[pid] = uid
            watchProcesses()
        } else {
            outputs[pid] = nil
        }
        try await settle(pid)
    }

    /// The Mac's output changed, or a device came or went: every tap is rebuilt onto
    /// the device it should play on now (an app's own device back on the Mac's while it is unplugged).
    static func outputChanged() {
        guard #available(macOS 14.4, *) else { return }
        for pid in managed { Task { try? await settle(pid) } }
    }

    /// An app opened or closed sound in a process (a browser's audio helper, a
    /// web view): its tap is rebuilt over the processes playing for it now.
    private static var watching = false
    private static func watchProcesses() {
        guard #available(macOS 14.4, *), !watching else { return }
        watching = true
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { for pid in managed { Task { try? await settle(pid) } } }
        }
    }

    /// Brings an app's tap in line with its gain, its sound processes and the
    /// output device: retuned, made, rebuilt or removed. One at a time per app;
    /// a change that comes meanwhile runs it again. The Core Audio work runs off
    /// the main thread: a tap can wait on the HAL (and on macOS's audio-capture consent) for a long time.
    @available(macOS 14.4, *)
    private static func settle(_ pid: pid_t) async throws {
        guard settling.insert(pid).inserted else { unsettled.insert(pid); return }
        defer { settling.remove(pid) }
        repeat {
            unsettled.remove(pid)
            if NSRunningApplication(processIdentifier: pid) == nil { gains[pid] = nil; outputs[pid] = nil }
            // The app's own device while it is connected, else the Mac's output.
            let own = outputs[pid].flatMap { uid in CoreAudioDevice.all().contains { $0.uid == uid && $0.hasOutput } ? uid : nil }
            let needed = gains[pid] != nil || own != nil, gain = gains[pid] ?? 1, tap = taps[pid] as? AppVolumeTap
            let objects = needed ? processObjects(of: pid) : [], output = own ?? CoreAudioDevice.defaultDevice(kind: "output")?.uid
            if let tap, needed, Set(tap.processes) == Set(objects), tap.output == output { tap.gain = gain; continue }
            if let tap { taps[pid] = nil; await Task.detached { tap.stop() }.value }
            guard needed, !objects.isEmpty, let output, !output.isEmpty else { continue }
            do { taps[pid] = try await Task.detached { try AppVolumeTap(processes: objects, gain: gain, output: output) }.value } catch {
                gains[pid] = nil; outputs[pid] = nil; throw error
            }
        } while unsettled.contains(pid)
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func processPID(_ object: AudioObjectID) -> pid_t? {
        property(object, kAudioProcessPropertyPID, pid_t(0)).flatMap { $0 > 0 ? $0 : nil }
    }

    private static func owner(_ pid: pid_t) -> pid_t {
        let app = responsiblePID(pid)
        return app > 0 ? app : pid
    }

    private static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects
    }

    /// Every process that plays for the app: the app itself and its helpers.
    private static func processObjects(of app: pid_t) -> [AudioObjectID] {
        processObjects().filter { processPID($0).map(owner) == app }
    }
}

/// One app's sound, tapped and replayed at a gain on one output device.
@available(macOS 14.4, *)
final class AppVolumeTap: @unchecked Sendable {
    /// Read on the audio thread every buffer; a Float write is atomic on arm64.
    nonisolated(unsafe) var gain: Float
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    let processes: [AudioObjectID]
    private(set) var output = ""

    init(processes: [AudioObjectID], gain: Float, output: String) throws {
        self.gain = gain
        self.processes = processes
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        description.name = "Gizmate app volume"
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
            throw WebGizmo.Problem("audio: macOS refused to tap that app's sound (allow Gizmate in Privacy & Security › Audio Recording)")
        }
        self.output = output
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
        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate) == noErr else { stop(); throw WebGizmo.Problem("audio: could not route that app's sound") }
        let created = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { [unowned self] _, input, _, output, _ in
            Self.mix(input, into: output, gain: self.gain)
        }
        guard created == noErr, AudioDeviceStart(aggregate, proc) == noErr else { stop(); throw WebGizmo.Problem("audio: could not start that app's sound") }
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
