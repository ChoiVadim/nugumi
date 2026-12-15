import CoreMediaIO
import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// `gizmate.audio`: every input and output device, which ones the Mac uses,
/// their volume and mute, and a mute that reaches every microphone at once.
enum AudioComponent: WebGizmoComponent {
    static let namespace = "audio"

    static let js = """
        audio: {
          devices: () => post('audio.devices'),
          setDefault: (uid, kind = 'output') => post('audio.setDefault', { uid, kind }),
          volume: (options = {}) => post('audio.volume', options),
          setVolume: (value, options = {}) => post('audio.setVolume', { value, ...options }),
          setMuted: (muted, options = {}) => post('audio.setMuted', { muted, ...options }),
          muteMicrophones: (muted = true) => post('audio.muteMicrophones', { muted }),
          apps: () => post('audio.apps'),
          inUse: () => post('audio.inUse'),
          setAppVolume: (app, volume) => post('audio.setAppVolume', { app: String(app), volume }),
          setAppOutput: (app, uid) => post('audio.setAppOutput', { app: String(app), uid: uid ?? '' }),
          on: (fn) => sub('audio', fn),
        },
    """

    static let docs = """
    // Sound devices (Core Audio). kind is 'output' (default), 'input' or 'system' (alerts); uid defaults to the device in use
    audio.devices(): Promise<{uid, name, transport, input, output, defaultInput, defaultOutput, systemOutput, volume?, inputVolume?, muted?, inputMuted?}[]>
        // transport: 'builtin' 'usb' 'bluetooth' 'hdmi' 'displayport' 'airplay' 'thunderbolt' 'virtual' 'aggregate'; volumes 0–1
    audio.setDefault(uid, kind?); audio.volume({uid?, kind?}?): Promise<{volume, muted}>
    audio.setVolume(0–1, {uid?, kind?}?); audio.setMuted(bool, {uid?, kind?}?)
    audio.muteMicrophones(bool?): Promise<{muted, devices, unconfirmed: [name]}>   // every input: mute switch and level 0; false puts levels back
    audio.on((event) => void)                     // {type: 'devices' | 'defaultOutput' | 'defaultInput'} when devices come, go or change;
        // {type: 'volume', uid, input} when a device's volume or mute changes, from anywhere
    audio.apps(): Promise<{pid, name, bundleID, path, playing, volume, output}[]>   // apps that use sound, playing first; icon: thumbnail(path);
        // output: the uid of the device the app plays on, or null for the Mac's output
    audio.inUse(): Promise<{microphone, camera, devices: [name]}>   // whether any app is recording from a microphone or a camera right now
        // (a call, a recording): devices names the microphones in use
    audio.setAppVolume(app, 0–2)                  // one app's own volume: bundle ID or pid; 1 as it is, 0 silent, 2 twice as loud (macOS 14.4+)
    audio.setAppOutput(app, uid | null)           // the output device one app plays on (a uid from devices()), while the rest play on the
        // Mac's; null puts it back on the Mac's output. A device unplugged sends it back there until it returns (macOS 14.4+)
    """

    private static var listening = false
    /// Devices whose volume and mute are listened to.
    private static var watched: Set<AudioDeviceID> = []
    /// Input levels before a microphone mute, to put back.
    private static var levelsBeforeMute: [AudioDeviceID: Float32] = [:]

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        listen()
        switch call.name {
        case "inUse":
            let busy = CoreAudioDevice.all().filter { $0.hasInput && $0.runningSomewhere }
            return ["microphone": !busy.isEmpty, "camera": CameraUse.anyRunning(), "devices": busy.map(\.name)]
        case "devices":
            return CoreAudioDevice.all().map(\.json)
        case "setDefault":
            let device = try CoreAudioDevice.named(call.string("uid"))
            guard call.acts("use \(device.name) for \(call.string("kind"))") else { return true }
            return CoreAudioDevice.setDefault(device.id, kind: call.string("kind"))
        case "volume":
            let (device, input) = try target(call)
            var out: [String: Any] = [:]
            out["volume"] = device.volume(input: input).map { Double($0) }
            out["muted"] = device.muted(input: input)
            return out
        case "setVolume":
            let (device, input) = try target(call)
            let value = Float32(min(1, max(0, call.number("value") ?? 0)))
            guard call.acts("set \(device.name) volume to \(value)") else { return true }
            guard device.setVolume(value, input: input) else { throw WebGizmo.Problem("audio.setVolume: \(device.name) has no adjustable volume") }
            return true
        case "setMuted":
            let (device, input) = try target(call)
            let muted = call.bool("muted") ?? true
            guard call.acts("\(muted ? "mute" : "unmute") \(device.name)") else { return true }
            guard device.setMuted(muted, input: input) else { throw WebGizmo.Problem("audio.setMuted: \(device.name) has no mute switch") }
            return true
        case "apps":
            return AudioMixer.apps()
        case "setAppVolume":
            let app = try runningApp(call)
            let volume = Float(min(2, max(0, call.number("volume") ?? 1)))
            guard call.acts("set \(app.localizedName ?? "that app") to \(Int(volume * 100))%") else { return true }
            try await AudioMixer.setVolume(volume, pid: app.processIdentifier)
            return true
        case "setAppOutput":
            let app = try runningApp(call)
            let uid = call.string("uid")
            let device = uid.isEmpty ? nil : try CoreAudioDevice.named(uid)
            if let device, !device.hasOutput { throw WebGizmo.Problem("audio.setAppOutput: \(device.name) plays no sound; pick a device with output: true") }
            guard call.acts("play \(app.localizedName ?? "that app") on \(device?.name ?? "the Mac's output")") else { return true }
            try await AudioMixer.setOutput(device?.uid, pid: app.processIdentifier)
            return true
        case "muteMicrophones":
            let muted = call.bool("muted") ?? true
            guard call.acts("\(muted ? "mute" : "unmute") every microphone") else { return ["muted": muted, "devices": 0, "unconfirmed": []] }
            var unconfirmed: [String] = []
            let inputs = CoreAudioDevice.all().filter(\.hasInput)
            for device in inputs {
                let switched = device.setMuted(muted, input: true)
                var leveled = false
                if muted {
                    if levelsBeforeMute[device.id] == nil, let level = device.volume(input: true) { levelsBeforeMute[device.id] = level }
                    leveled = device.setVolume(0, input: true)
                } else if let level = levelsBeforeMute.removeValue(forKey: device.id) {
                    leveled = device.setVolume(level, input: true)
                }
                if !switched && !leveled && muted { unconfirmed.append(device.name) }
            }
            return ["muted": muted, "devices": inputs.count, "unconfirmed": unconfirmed]
        default:
            throw call.unknown()
        }
    }

    /// The app a per-app call names, by bundle ID or pid.
    private static func runningApp(_ call: WebGizmoCall) throws -> NSRunningApplication {
        let id = call.string("app")
        let app = Int32(id).flatMap { NSRunningApplication(processIdentifier: $0) }
            ?? NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }
        guard let app else { throw WebGizmo.Problem("audio.\(call.name): \(id) is not running") }
        return app
    }

    private static func target(_ call: WebGizmoCall) throws -> (CoreAudioDevice, Bool) {
        let kind = call.string("kind").isEmpty ? "output" : call.string("kind")
        let uid = call.string("uid")
        let device = uid.isEmpty ? CoreAudioDevice.defaultDevice(kind: kind) : try CoreAudioDevice.named(uid)
        guard let device else { throw WebGizmo.Problem("audio: no \(kind) device") }
        return (device, kind == "input")
    }

    private static func listen() {
        guard !listening else { return }
        listening = true
        let events: [(AudioObjectPropertySelector, String)] = [
            (kAudioHardwarePropertyDevices, "devices"), (kAudioHardwarePropertyDefaultOutputDevice, "defaultOutput"),
            (kAudioHardwarePropertyDefaultInputDevice, "defaultInput"),
        ]
        for (selector, type) in events {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
                MainActor.assumeIsolated {
                    if type == "defaultOutput" { AudioMixer.outputChanged() }
                    // A device an app was sent to may have gone, or come back.
                    if type == "devices" { watchLevels(); AudioMixer.outputChanged() }
                    WebGizmos.shared.broadcast("audio", ["type": type])
                }
            }
        }
        watchLevels()
    }

    /// Every device's volume and mute, both ways, so a slider or a mute icon
    /// follows a change made with the keyboard or in System Settings.
    private static func watchLevels() {
        for device in CoreAudioDevice.all() where !watched.contains(device.id) {
            watched.insert(device.id)
            let uid = device.uid
            for input in [false, true] {
                for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
                                                             mElement: kAudioObjectPropertyElementMain)
                    guard AudioObjectHasProperty(device.id, &address) else { continue }
                    AudioObjectAddPropertyListenerBlock(device.id, &address, .main) { _, _ in
                        MainActor.assumeIsolated { WebGizmos.shared.broadcast("audio", ["type": "volume", "uid": uid, "input": input]) }
                    }
                }
            }
        }
    }
}

/// One Core Audio device, read through the property calls every sound utility uses.
struct CoreAudioDevice {
    let id: AudioDeviceID

    private static func address(_ selector: AudioObjectPropertySelector, input: Bool? = nil, element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        let scope = input.map { $0 ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput } ?? kAudioObjectPropertyScopeGlobal
        return AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func get<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var address = address, value = initial, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func set<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var address = address, value = value
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(object, &address), AudioObjectIsPropertySettable(object, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private func string(_ selector: AudioObjectPropertySelector) -> String {
        var address = Self.address(selector), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let text = value?.takeRetainedValue() else { return "" }
        return text as String
    }

    private func channels(input: Bool) -> Int {
        var address = Self.address(kAudioDevicePropertyStreamConfiguration, input: input), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    var name: String { string(kAudioObjectPropertyName) }
    var uid: String { string(kAudioDevicePropertyDeviceUID) }
    var hasInput: Bool { channels(input: true) > 0 }
    /// Some app has this device running: recording from it, for an input.
    var runningSomewhere: Bool { (Self.get(id, Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) ?? 0) != 0 }
    var hasOutput: Bool { channels(input: false) > 0 }

    var transport: String {
        let kinds: [UInt32: String] = [
            kAudioDeviceTransportTypeBuiltIn: "builtin", kAudioDeviceTransportTypeUSB: "usb", kAudioDeviceTransportTypeBluetooth: "bluetooth",
            kAudioDeviceTransportTypeBluetoothLE: "bluetooth", kAudioDeviceTransportTypeHDMI: "hdmi", kAudioDeviceTransportTypeDisplayPort: "displayport",
            kAudioDeviceTransportTypeAirPlay: "airplay", kAudioDeviceTransportTypeThunderbolt: "thunderbolt", kAudioDeviceTransportTypeVirtual: "virtual",
            kAudioDeviceTransportTypeAggregate: "aggregate",
        ]
        return Self.get(id, Self.address(kAudioDevicePropertyTransportType), UInt32(0)).flatMap { kinds[$0] } ?? "other"
    }

    /// The device's master level: the virtual main volume where it has one, else
    /// its main element, else its first channel.
    func volume(input: Bool) -> Float32? {
        Self.get(id, Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: input), Float32(0))
            ?? Self.get(id, Self.address(kAudioDevicePropertyVolumeScalar, input: input), Float32(0))
            ?? Self.get(id, Self.address(kAudioDevicePropertyVolumeScalar, input: input, element: 1), Float32(0))
    }

    func setVolume(_ value: Float32, input: Bool) -> Bool {
        if Self.set(id, Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, input: input), value) { return true }
        if Self.set(id, Self.address(kAudioDevicePropertyVolumeScalar, input: input), value) { return true }
        let left = Self.set(id, Self.address(kAudioDevicePropertyVolumeScalar, input: input, element: 1), value)
        let right = Self.set(id, Self.address(kAudioDevicePropertyVolumeScalar, input: input, element: 2), value)
        return left || right
    }

    func muted(input: Bool) -> Bool? {
        Self.get(id, Self.address(kAudioDevicePropertyMute, input: input), UInt32(0)).map { $0 != 0 }
    }

    func setMuted(_ muted: Bool, input: Bool) -> Bool {
        Self.set(id, Self.address(kAudioDevicePropertyMute, input: input), UInt32(muted ? 1 : 0))
    }

    @MainActor var json: [String: Any] {
        let defaults = Self.defaults()
        var out: [String: Any] = [
            "uid": uid, "name": name, "transport": transport, "input": hasInput, "output": hasOutput,
            "defaultInput": defaults.input == id, "defaultOutput": defaults.output == id, "systemOutput": defaults.system == id,
        ]
        if hasOutput { out["volume"] = volume(input: false).map { Double($0) }; out["muted"] = muted(input: false) }
        if hasInput { out["inputVolume"] = volume(input: true).map { Double($0) }; out["inputMuted"] = muted(input: true) }
        return out
    }

    // MARK: - The system's devices

    static func all() -> [CoreAudioDevice] {
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        // Not the private devices per-app sound plays through (`AppVolumeTap`): this process sees them, nobody picks them.
        return ids.map(CoreAudioDevice.init).filter { ($0.hasInput || $0.hasOutput) && !$0.uid.hasPrefix("gizmate-volume-") }
    }

    static func named(_ uid: String) throws -> CoreAudioDevice {
        guard let device = all().first(where: { $0.uid == uid }) else { throw WebGizmo.Problem("audio: no device \(uid); take uids from audio.devices()") }
        return device
    }

    private static let selectors: [String: AudioObjectPropertySelector] = [
        "output": kAudioHardwarePropertyDefaultOutputDevice, "input": kAudioHardwarePropertyDefaultInputDevice,
        "system": kAudioHardwarePropertyDefaultSystemOutputDevice,
    ]

    static func defaults() -> (output: AudioDeviceID?, input: AudioDeviceID?, system: AudioDeviceID?) {
        let system = AudioObjectID(kAudioObjectSystemObject)
        func one(_ kind: String) -> AudioDeviceID? { get(system, address(selectors[kind]!), AudioDeviceID(0)) }
        return (one("output"), one("input"), one("system"))
    }

    static func defaultDevice(kind: String) -> CoreAudioDevice? {
        let found: AudioDeviceID?
        switch kind {
        case "input": found = defaults().input
        case "system": found = defaults().system
        default: found = defaults().output
        }
        return found.map(CoreAudioDevice.init)
    }

    static func setDefault(_ device: AudioDeviceID, kind: String) -> Bool {
        set(AudioObjectID(kAudioObjectSystemObject), address(selectors[kind] ?? kAudioHardwarePropertyDefaultOutputDevice), device)
    }
}

/// Whether any camera is running, from Core Media IO: the green light's own answer.
enum CameraUse {
    static func anyRunning() -> Bool {
        func address(_ selector: Int) -> CMIOObjectPropertyAddress {
            CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                      mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        }
        var devices = address(kCMIOHardwarePropertyDevices), size: UInt32 = 0, used: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &devices, 0, nil, &size) == 0 else { return false }
        var ids = [CMIODeviceID](repeating: 0, count: Int(size) / MemoryLayout<CMIODeviceID>.size)
        guard CMIOObjectGetPropertyData(system, &devices, 0, nil, size, &used, &ids) == 0 else { return false }
        return ids.contains { id in
            var running = address(kCMIODevicePropertyDeviceIsRunningSomewhere), value: UInt32 = 0, got: UInt32 = 0
            return CMIOObjectGetPropertyData(id, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &value) == 0 && value != 0
        }
    }
}
