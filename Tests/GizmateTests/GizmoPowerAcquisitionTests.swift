import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 18, request 8: "the battery level and time remaining on
/// the left edge" parsed pmset's prose in python, and its first parser
/// missed the line optimized charging writes. The battery is an
/// acquisition: one record off IOKit, no permission, read over MCP too.
@MainActor
final class GizmoPowerAcquisitionTests: XCTestCase {
    /// The six readings the tester's parser had to handle, as records.
    func testTheRecordCarriesTheChargeTheStateAndTheMinutesWhenKnown() {
        let draining = PowerAcquisition.value(from: .init(currentCapacity: 83, minutesToEmpty: 312, health: "Good"))
        XCTAssertEqual(draining, .object([
            "percent": .number(83), "charging": .bool(false), "pluggedIn": .bool(false), "fullyCharged": .bool(false),
            "lowPowerMode": .bool(false), "minutesRemaining": .number(312), "health": .string("Good"),
        ]))
        let charging = PowerAcquisition.value(from: .init(currentCapacity: 41, charging: true, pluggedIn: true, minutesToEmpty: 200, minutesToFull: 65))
        XCTAssertEqual(charging["minutesRemaining"], .number(65), "to full while charging")
        XCTAssertEqual(charging["charging"], .bool(true))
        XCTAssertEqual(charging["pluggedIn"], .bool(true))
        let calculating = PowerAcquisition.value(from: .init(currentCapacity: 77, charging: true, pluggedIn: true))
        XCTAssertNil(calculating["minutesRemaining"], "macOS is still working it out")
        let held = PowerAcquisition.value(from: .init(currentCapacity: 80, pluggedIn: true, minutesToEmpty: 400))
        XCTAssertNil(held["minutesRemaining"], "plugged in and not charging: nothing is being counted")
        XCTAssertEqual(held["charging"], .bool(false))
        XCTAssertEqual(held["pluggedIn"], .bool(true))
        let full = PowerAcquisition.value(from: .init(currentCapacity: 100, charged: true, pluggedIn: true))
        XCTAssertEqual(full["fullyCharged"], .bool(true))
        XCTAssertNil(full["minutesRemaining"])
        let low = PowerAcquisition.value(from: .init(currentCapacity: 5, minutesToEmpty: 9, lowPowerMode: true))
        XCTAssertEqual(low["minutesRemaining"], .number(9))
        XCTAssertEqual(low["lowPowerMode"], .bool(true))
        // The percent is of the battery's own maximum, whole and within range.
        XCTAssertEqual(PowerAcquisition.value(from: .init(currentCapacity: 4123, maxCapacity: 5000))["percent"], .number(82))
        XCTAssertEqual(PowerAcquisition.value(from: .init(currentCapacity: 120))["percent"], .number(100))
        XCTAssertNil(PowerAcquisition.value(from: .init(currentCapacity: 50, health: ""))["health"])
    }

    /// IOKit's description, as this Mac reported it on AC, fully charged.
    func testABatteryIsReadOffIOKitsDescription() throws {
        let description: [String: Any] = [
            "Type": "InternalBattery", "Is Present": true, "Current Capacity": 100, "Max Capacity": 100,
            "Is Charged": true, "Is Charging": false, "Power Source State": "AC Power",
            "Time to Empty": 0, "Time to Full Charge": 0, "BatteryHealth": "Good", "LPM Active": 0, "Name": "InternalBattery-0",
        ]
        let battery = try XCTUnwrap(PowerAcquisition.Battery(description: description))
        XCTAssertEqual(battery, .init(currentCapacity: 100, maxCapacity: 100, charging: false, charged: true, pluggedIn: true, minutesToEmpty: nil, minutesToFull: nil, lowPowerMode: false, health: "Good"))
        var draining = description
        draining["Power Source State"] = "Battery Power"
        draining["Is Charged"] = false
        draining["Current Capacity"] = 83
        draining["Time to Empty"] = 312
        draining["Time to Full Charge"] = -1
        draining["LPM Active"] = 1
        XCTAssertEqual(PowerAcquisition.Battery(description: draining), .init(currentCapacity: 83, pluggedIn: false, minutesToEmpty: 312, minutesToFull: nil, lowPowerMode: true, health: "Good"))
        XCTAssertNil(PowerAcquisition.Battery(description: ["Type": "UPS", "Current Capacity": 50]), "only the internal battery")
        var absent = description
        absent["Is Present"] = false
        XCTAssertNil(PowerAcquisition.Battery(description: absent))
    }

    /// This Mac's own battery, when it has one; a desktop says why not.
    func testTheRealMacHasABatteryOrSaysItHasNone() throws {
        if let reason = PowerAcquisition.unavailableReason {
            XCTAssertEqual(reason, PowerAcquisition.noBatteryReason)
            XCTAssertThrowsError(try PowerAcquisition.value())
        } else {
            let record = try XCTUnwrap(PowerAcquisition.value().objectValue)
            for key in ["percent", "charging", "pluggedIn", "fullyCharged", "lowPowerMode"] { XCTAssertNotNil(record[key], key) }
            XCTAssertEqual(PowerAcquisition.shape, "{percent, charging, pluggedIn, fullyCharged, minutesRemaining, lowPowerMode, health}")
        }
    }

    func testTheCatalogListsItAsARecordAcquisitionReadOverMCPAndByALifecycleRun() throws {
        XCTAssertTrue(GizmoComponentCatalog.acquisitions.contains("power"))
        XCTAssertFalse(GizmoComponentCatalog.personAcquisitions.contains("power"), "waits for nobody")
        XCTAssertTrue(GizmoPlatform.headlessAcquisitions.contains("power"), "read over MCP, like the locale")
        let permission = try XCTUnwrap(GizmoComponentCatalog.permissions["input.power"])
        XCTAssertTrue(permission.contains("a run over MCP acquires it too, and a lifecycle run may read it"), permission)
        func manifest(type: GizmoDataTypeV2, multiple: Bool = false) -> GizmoManifestV2 {
            .init(id: "user.battery", revision: "1", name: "Battery", origin: .user, experience: .app, operations: [
                .init(id: "read", inputs: [.init(name: "battery", type: type, multiple: multiple, acquisition: ["power"])],
                      execution: .init(runtime: .python, entry: "main.py")),
            ], views: [.init(id: "level", component: "text", bindings: ["content": .init(source: .state, path: ["line"])])],
            lifecycle: .init(onInterval: "read", intervalSeconds: 60),
            state: .init(defaultValue: .object(["line": .string("")])))
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(type: .record)), "the tester's resident, with no pmset: a lifecycle run reads the battery")
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(type: .text))) { error in
            XCTAssertEqual(error.localizedDescription, "input \"battery\" of operation \"read\" acquires power, which supplies one record \(PowerAcquisition.shape); declare it as type record, not multiple.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(type: .record, multiple: true)))
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("power = the Mac's battery, as one record \(PowerAcquisition.shape): percent (0 to 100), charging, pluggedIn, fullyCharged, minutesRemaining (to full while charging, to empty on battery; absent while macOS is still working it out or nothing is being counted, as when plugged in and full or held below full by optimized charging), lowPowerMode and health (Good, Fair, Poor, when reported), read through IOKit and asking nothing, so the operation onInterval runs may read it and a battery resident needs no pmset; declare that input as type record, and on a Mac with no battery capabilities_list lists it unavailable."), guide)
        XCTAssertTrue(guide.contains("locale and power, which ask nobody, are read as on the Mac"))
        XCTAssertEqual(GizmoPlatform.listed(["locale", "power"]), "locale and power")
        XCTAssertEqual(GizmoPlatform.listed(["a", "b", "c"]), "a, b and c")
        XCTAssertEqual(GizmoPlatform.listed(["locale"]), "locale")
    }

    /// A Mac with no battery says so in capabilities_list; the acquisition
    /// still stages, since the gizmo may be built for a laptop.
    func testAMacWithNoBatteryListsItUnavailable() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("power-availability-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        platform.unavailability["power"] = { PowerAcquisition.noBatteryReason }
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let listing = try await host.handle("capabilities.list", params: .object([:]), sessionID: "mcp")
        XCTAssertEqual(listing["unavailable"]?["power"], .string("This Mac reports no battery, so there is no power to read."))
        XCTAssertTrue(listing["acquisitions"]?.arrayValue?.contains(.string("power")) ?? false)
    }
}
