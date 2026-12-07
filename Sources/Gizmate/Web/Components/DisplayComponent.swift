import AppKit
import CoreGraphics
import IOKit

/// `gizmate.display`: brightness of the built-in screen (DisplayServices, the
/// framework the brightness keys use), brightness, volume and mute of an
/// external monitor over DDC/CI, and software dimming of any screen.
enum DisplayComponent: WebGizmoComponent {
    static let namespace = "display"

    static let js = """
        display: {
          list: () => post('display.list'),
          setBrightness: (id, value) => post('display.setBrightness', { id, value }),
          dim: (id, value) => post('display.dim', { id, value }),
          setVolume: (id, value) => post('display.setVolume', { id, value }),
          setMuted: (id, muted) => post('display.setMuted', { id, muted }),
        },
    """

    static let docs = """
    // Displays. id from display.list(); values 0–1
    display.list(): Promise<{id, screen, name, builtin, main, brightness?, volume?, dim, ddc}[]>   // brightness, volume: what the screen reports (built-in, or a monitor that answers DDC)
        // id is the display's own number; screen is its id in windows.screens(), toast and openWindow
    display.setBrightness(id, value)              // built-in screen, or a DDC monitor's own backlight
    display.dim(id, value)                        // any screen, in software, on top of its brightness: 1 is normal; lasts while Gizmate runs
    display.setVolume(id, value); display.setMuted(id, bool)   // a monitor's own speakers, over DDC
    """

    private static var dims: [CGDirectDisplayID: Double] = [:]

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        if call.name == "list" { return await Task.detached { displays() }.value }
        guard let id = (call.args["id"] as? NSNumber)?.uint32Value, NSScreen.screens.contains(where: { $0.displayID == id }) else {
            throw WebGizmo.Problem("display: no display \(String(describing: call.args["id"])); take ids from display.list()")
        }
        let value = min(1, max(0, call.number("value") ?? 1))
        guard call.acts("\(call.name) display \(id)") else { return true }
        switch call.name {
        case "setBrightness":
            if CGDisplayIsBuiltin(id) != 0 {
                guard let set = DisplayServices.set, set(id, Float(value)) == 0 else { throw WebGizmo.Problem("display.setBrightness: the built-in screen refused") }
                return true
            }
            return try await ddc(id, vcp: 0x10, fraction: value)
        case "dim":
            dims[id] = value
            applyDims()
            return true
        case "setVolume":
            return try await ddc(id, vcp: 0x62, fraction: value)
        case "setMuted":
            return try await ddc(id, vcp: 0x8D, raw: call.bool("muted") ?? true ? 1 : 2)
        default:
            throw call.unknown()
        }
    }

    /// Gamma dims, reapplied after the screens change, which resets them.
    static func applyDims() {
        guard !dims.isEmpty else { return }
        CGDisplayRestoreColorSyncSettings()
        if dims.values.allSatisfy({ $0 >= 1 }) { dims = [:]; return }
        for (id, value) in dims where value < 1 {
            let top = Float(max(0.05, value))
            CGSetDisplayTransferByFormula(id, 0, top, 1, 0, top, 1, 0, top, 1)
        }
    }

    nonisolated private static func displays() -> [[String: Any]] {
        let services = DDC.services()
        // Off the main thread: a monitor that does not answer costs three tries of 50 ms each.
        let fraction = { (reading: (current: UInt16, max: UInt16)?) in reading.flatMap { $0.max > 0 ? Double($0.current) / Double($0.max) : nil } }
        let levels = services.mapValues { (brightness: fraction(DDC.read($0, vcp: 0x10)), volume: fraction(DDC.read($0, vcp: 0x62))) }
        return DispatchQueue.main.sync {
            NSScreen.screens.enumerated().compactMap { index, screen -> [String: Any]? in
                guard let id = screen.displayID else { return nil }
                var out: [String: Any] = ["id": Int(id), "screen": index, "name": screen.localizedName, "builtin": CGDisplayIsBuiltin(id) != 0,
                                          "main": CGDisplayIsMain(id) != 0, "dim": dims[id] ?? 1, "ddc": services[id] != nil]
                if CGDisplayIsBuiltin(id) != 0, let get = DisplayServices.get {
                    var level: Float = 0
                    if get(id, &level) == 0 { out["brightness"] = Double(level) }
                } else if let level = levels[id] {
                    out["brightness"] = level.brightness
                    out["volume"] = level.volume
                }
                return out
            }
        }
    }

    private static func ddc(_ id: CGDirectDisplayID, vcp: UInt8, fraction: Double? = nil, raw: UInt16? = nil) async throws -> Bool {
        try await Task.detached {
            guard let service = DDC.services()[id] else {
                throw WebGizmo.Problem("display: this monitor does not answer DDC (some do not, and none do through some docks)")
            }
            let maximum = DDC.read(service, vcp: vcp)?.max ?? 100
            let value = raw ?? UInt16((Double(maximum) * (fraction ?? 0)).rounded())
            return DDC.write(service, vcp: vcp, value: value)
        }.value
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}

/// The brightness calls in the private DisplayServices framework.
private enum DisplayServices {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    static let get: Get? = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    static let set: Set? = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }
}

/// DDC/CI over the I²C bus Apple silicon exposes through IOAVService.
private enum DDC {
    typealias Service = CFTypeRef
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private static let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
    private static let create = dlsym(iokit, "IOAVServiceCreateWithService").map { unsafeBitCast($0, to: Create.self) }
    private static let readI2C = dlsym(iokit, "IOAVServiceReadI2C").map { unsafeBitCast($0, to: Transfer.self) }
    private static let writeI2C = dlsym(iokit, "IOAVServiceWriteI2C").map { unsafeBitCast($0, to: Transfer.self) }

    /// Every external monitor's AV service, by the display it drives: each
    /// framebuffer in the registry is followed by its DCPAVServiceProxy, and a
    /// framebuffer's product attributes match one display's vendor, model and serial.
    static func services() -> [CGDirectDisplayID: Service] {
        guard let create else { return [:] }
        var displays = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetOnlineDisplayList(16, &displays, &count)
        var unclaimed = displays.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
        var found: [CGDirectDisplayID: Service] = [:]
        var iterator = io_iterator_t()
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var attributes: [String: Any]?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &name)
            let entryName = String(cString: name)
            if entryName.hasPrefix("AppleCLCD2") || entryName.hasPrefix("IOMobileFramebufferShim") {
                attributes = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any]
            } else if entryName == "DCPAVServiceProxy",
                      IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String == "External",
                      let service = create(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                let product = attributes?["ProductAttributes"] as? [String: Any]
                let vendor = product?["LegacyManufacturerID"] as? UInt32, model = product?["ProductID"] as? UInt32, serial = product?["SerialNumber"] as? UInt32
                let match = unclaimed.firstIndex { id in
                    (vendor == nil || CGDisplayVendorNumber(id) == vendor!) && (model == nil || CGDisplayModelNumber(id) == model!)
                        && (serial == nil || serial == 0 || CGDisplaySerialNumber(id) == serial!)
                } ?? (unclaimed.isEmpty ? nil : 0)
                if let match { found[unclaimed.remove(at: match)] = service }
                attributes = nil
            }
        }
        return found
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt8 { bytes.reduce(0x6E ^ 0x51) { $0 ^ $1 } }

    static func read(_ service: Service, vcp: UInt8) -> (current: UInt16, max: UInt16)? {
        guard let readI2C, let writeI2C else { return nil }
        var request: [UInt8] = [0x82, 0x01, vcp]
        request.append(checksum(request))
        for _ in 0..<3 {
            guard writeI2C(service, 0x37, 0x51, &request, UInt32(request.count)) == kIOReturnSuccess else { continue }
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            guard readI2C(service, 0x37, 0x51, &reply, 12) == kIOReturnSuccess, reply[3] == vcp || reply[4] == vcp else { continue }
            return (UInt16(reply[8]) << 8 | UInt16(reply[9]), UInt16(reply[6]) << 8 | UInt16(reply[7]))
        }
        return nil
    }

    static func write(_ service: Service, vcp: UInt8, value: UInt16) -> Bool {
        guard let writeI2C else { return false }
        var packet: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xff)]
        packet.append(checksum(packet))
        // Monitors drop a single write now and then; twice is what every DDC tool sends.
        let first = writeI2C(service, 0x37, 0x51, &packet, UInt32(packet.count)) == kIOReturnSuccess
        usleep(20_000)
        let second = writeI2C(service, 0x37, 0x51, &packet, UInt32(packet.count)) == kIOReturnSuccess
        return first || second
    }
}
