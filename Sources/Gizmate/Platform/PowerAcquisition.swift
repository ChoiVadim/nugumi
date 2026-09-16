import Foundation
import IOKit.ps
import GizmateToolAgentCore

/// The `power` acquisition: the Mac's battery as one record, asking nobody
/// anything.
///
/// tester1 round 18, request 8: "the battery level and time remaining on
/// the left edge" parsed `pmset -g batt`'s prose in python, and the first
/// parser missed "AC attached; not charging", the line optimized charging
/// writes. IOKit's power sources hold the same facts as numbers: the
/// charge, whether it is charging or plugged in or full, the minutes to
/// empty or to full when macOS has worked them out, low power mode and
/// the battery's health. Read over MCP too, like the locale: it holds
/// nothing of the screen and waits for nobody.
enum PowerAcquisition {
    static let acquisition = "power"

    /// What the record carries, for the guide and the diagnostics.
    static let shape = "{percent, charging, pluggedIn, fullyCharged, minutesRemaining, lowPowerMode, health}"

    static let noBatteryReason = "This Mac reports no battery, so there is no power to read."

    /// A Mac with no battery (a desktop) cannot serve it, and says so in
    /// capabilities_list.
    static var unavailableReason: String? { batteries().isEmpty ? noBatteryReason : nil }

    /// One battery as IOKit describes it, so a test can hand one in.
    struct Battery: Equatable, Sendable {
        var currentCapacity: Double
        var maxCapacity: Double = 100
        var charging = false
        var charged = false
        var pluggedIn = false
        /// Minutes, nil while macOS is still working it out or nothing is being counted.
        var minutesToEmpty: Int? = nil
        var minutesToFull: Int? = nil
        var lowPowerMode = false
        var health: String? = nil

        init(currentCapacity: Double, maxCapacity: Double = 100, charging: Bool = false, charged: Bool = false, pluggedIn: Bool = false,
             minutesToEmpty: Int? = nil, minutesToFull: Int? = nil, lowPowerMode: Bool = false, health: String? = nil) {
            self.currentCapacity = currentCapacity
            self.maxCapacity = maxCapacity
            self.charging = charging
            self.charged = charged
            self.pluggedIn = pluggedIn
            self.minutesToEmpty = minutesToEmpty
            self.minutesToFull = minutesToFull
            self.lowPowerMode = lowPowerMode
            self.health = health
        }

        /// From `IOPSGetPowerSourceDescription`'s dictionary; nil for a
        /// source that is no internal battery, or one not present.
        init?(description: [String: Any]) {
            guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  description[kIOPSIsPresentKey] as? Bool ?? true,
                  let current = description[kIOPSCurrentCapacityKey] as? Double ?? (description[kIOPSCurrentCapacityKey] as? Int).map(Double.init) else { return nil }
            currentCapacity = current
            maxCapacity = description[kIOPSMaxCapacityKey] as? Double ?? (description[kIOPSMaxCapacityKey] as? Int).map(Double.init) ?? 100
            charging = description[kIOPSIsChargingKey] as? Bool ?? false
            charged = description[kIOPSIsChargedKey] as? Bool ?? false
            pluggedIn = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            // IOKit writes 0 for "nothing to count" and -1 for "still calculating".
            minutesToEmpty = (description[kIOPSTimeToEmptyKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
            minutesToFull = (description[kIOPSTimeToFullChargeKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
            lowPowerMode = (description["LPM Active"] as? Int ?? 0) != 0 || description["LPM Active"] as? Bool == true
            health = description[kIOPSBatteryHealthKey] as? String
        }
    }

    /// The internal batteries IOKit lists now: one on a laptop, none on a desktop.
    static func batteries() -> [Battery] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { source in
            (IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]).flatMap(Battery.init(description:))
        }
    }

    /// One record: `percent` (0 to 100), `charging`, `pluggedIn`,
    /// `fullyCharged` and `lowPowerMode` always; `minutesRemaining` to full
    /// while charging and to empty on battery, absent while macOS is still
    /// working it out or nothing is being counted (plugged in and full, or
    /// held below full by optimized charging); `health` when reported.
    static func value(from battery: Battery) -> GizmoValueV2 {
        let percent = battery.maxCapacity > 0 ? (battery.currentCapacity / battery.maxCapacity * 100).rounded() : battery.currentCapacity
        var record: [String: GizmoValueV2] = [
            "percent": .number(min(100, max(0, percent))),
            "charging": .bool(battery.charging),
            "pluggedIn": .bool(battery.pluggedIn),
            "fullyCharged": .bool(battery.charged),
            "lowPowerMode": .bool(battery.lowPowerMode),
        ]
        if battery.charging, let minutes = battery.minutesToFull { record["minutesRemaining"] = .number(Double(minutes)) }
        else if !battery.pluggedIn, let minutes = battery.minutesToEmpty { record["minutesRemaining"] = .number(Double(minutes)) }
        if let health = battery.health, !health.isEmpty { record["health"] = .string(health) }
        return .object(record)
    }

    /// The Mac's battery now, or the reason there is none.
    static func value() throws -> GizmoValueV2 {
        guard let battery = batteries().first else { throw GizmoPlatformError.execution(noBatteryReason) }
        return value(from: battery)
    }
}
