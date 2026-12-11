import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// `gizmate.power`: the battery as the Mac reports it, and keeping the Mac
/// (or its display) awake for as long as a gizmo asks.
enum PowerComponent: WebGizmoComponent {
    static let namespace = "power"

    static let js = """
        power: {
          battery: () => post('power.battery'),
          keepAwake: (options = {}) => post('power.keepAwake', options),
          allowSleep: (id) => post('power.allowSleep', { id }),
          sleepDisplay: () => post('power.sleepDisplay'),
          lowPowerMode: () => post('power.lowPowerMode'),
          setLowPowerMode: (on, options = {}) => post('power.setLowPowerMode', { on: !!on, ...options }),
        },
    """

    static let docs = """
    // Power
    power.battery(): Promise<{present, percent, charging, source: 'AC'|'Battery', minutesLeft, minutesToFull, cycles, health, capacity, designCapacity, temperature, watts} >
        // health in percent of design capacity; temperature °C; watts negative while discharging
    power.keepAwake({display?: bool, reason?}?): Promise<id>   // the Mac (display too with display: true) stays awake until allowSleep(id) or the gizmo closes
    power.allowSleep(id); power.sleepDisplay()
    power.lowPowerMode(): Promise<{on, battery, ac}>   // on: in effect now; battery and ac: whether it is set for each power source
    power.setLowPowerMode(on, {source?: 'battery' | 'ac' | 'all'}?): Promise<true>   // macOS asks for an administrator's password
        // each time (pmset is root's). source defaults to all. Not run in a preview
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "battery":
            return battery()
        case "keepAwake":
            guard call.acts("keep the Mac awake") else { return 0 }
            let type = (call.bool("display") ?? false ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
            let reason = (call.args["reason"] as? String ?? "\(call.instance.gizmo.name) keeps the Mac awake") as CFString
            var id: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &id) == kIOReturnSuccess else {
                throw WebGizmo.Problem("power.keepAwake: macOS refused the assertion")
            }
            call.instance.assertions.insert(id)
            return Int(id)
        case "allowSleep":
            guard let id = (call.args["id"] as? NSNumber)?.uint32Value, call.instance.assertions.remove(id) != nil else { return false }
            return IOPMAssertionRelease(id) == kIOReturnSuccess
        case "lowPowerMode":
            let custom = await WebGizmoBridge.exec("/usr/bin/pmset -g custom", args: [], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
            var section = "", modes: [String: Bool] = [:]
            for line in (custom["stdout"] as? String ?? "").split(separator: "\n") {
                if line.hasSuffix(":") { section = line.lowercased().hasPrefix("battery") ? "battery" : "ac"; continue }
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                if parts.count >= 2, ["powermode", "lowpowermode"].contains(String(parts[0])) { modes[section] = parts[1] != "0" }
            }
            return ["on": ProcessInfo.processInfo.isLowPowerModeEnabled, "battery": modes["battery"] ?? false, "ac": modes["ac"] ?? false]
        case "setLowPowerMode":
            let flag = ["battery": "-b", "ac": "-c"][call.string("source")] ?? "-a"
            guard call.acts("turn Low Power Mode \(call.bool("on") == true ? "on" : "off")") else { return true }
            let command = "/usr/bin/pmset \(flag) powermode \(call.bool("on") == true ? 1 : 0)"
            let result = await WebGizmoBridge.exec("osascript -e 'on run argv' -e 'do shell script (item 1 of argv) with administrator privileges' -e 'end run' \"$1\"",
                                                   args: [command], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 300)
            guard result["code"] as? Int == 0 else {
                let error = (result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                throw WebGizmo.Problem(error.contains("-128") ? "power.setLowPowerMode: the person cancelled" : "power.setLowPowerMode: \(error)")
            }
            return true
        case "sleepDisplay":
            guard call.acts("put the display to sleep") else { return true }
            try Process.run(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["displaysleepnow"])
            return true
        default:
            throw call.unknown()
        }
    }

    /// Where power comes from now, and the battery's charge.
    static func sourceInfo() -> [String: Any] {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        var out: [String: Any] = ["source": type == kIOPSBatteryPowerValue ? "Battery" : "AC"]
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        if let first = sources.first, let description = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue() as? [String: Any],
           let current = description[kIOPSCurrentCapacityKey] as? Int, let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 {
            out["percent"] = current * 100 / max
        }
        return out
    }

    static func battery() -> [String: Any] {
        var out = sourceInfo()
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        guard let first = sources.first, let description = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue() as? [String: Any],
              description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else {
            out["present"] = false
            return out
        }
        out["present"] = true
        out["charging"] = description[kIOPSIsChargingKey] as? Bool ?? false
        if let minutes = description[kIOPSTimeToEmptyKey] as? Int, minutes > 0 { out["minutesLeft"] = minutes }
        if let minutes = description[kIOPSTimeToFullChargeKey] as? Int, minutes > 0 { out["minutesToFull"] = minutes }
        // The battery's own registry entry has what the power-source API leaves out.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        if service != 0, IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess,
           let battery = properties?.takeRetainedValue() as? [String: Any] {
            out["cycles"] = battery["CycleCount"]
            let maximum = battery["AppleRawMaxCapacity"] as? Int ?? battery["MaxCapacity"] as? Int
            let design = battery["DesignCapacity"] as? Int
            out["capacity"] = maximum
            out["designCapacity"] = design
            if let maximum, let design, design > 0 { out["health"] = min(100, Double(maximum) / Double(design) * 100).rounded() }
            if let temperature = battery["Temperature"] as? Int { out["temperature"] = Double(temperature) / 100 }
            if let volts = battery["Voltage"] as? Int, let amps = battery["Amperage"] as? Int {
                out["watts"] = (Double(volts) / 1000 * Double(amps) / 1000 * 10).rounded() / 10
            }
        }
        return out
    }
}
