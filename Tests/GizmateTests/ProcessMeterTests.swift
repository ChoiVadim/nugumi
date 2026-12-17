@testable import Gizmate
import XCTest

/// `system.processes`' per-process readings: what a process used between two reads, and the network sampler.
final class ProcessMeterTests: XCTestCase {
    /// A process spinning one core reads near 100% CPU and some watts; a quiet one reads near nothing.
    func testABusyProcessReadsItsCPUAndEnergy() async throws {
        let busy = Process()
        busy.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
        busy.standardOutput = FileHandle.nullDevice
        try busy.run()
        defer { busy.terminate() }
        let quiet = Process()
        quiet.executableURL = URL(fileURLWithPath: "/bin/sleep")
        quiet.arguments = ["30"]
        try quiet.run()
        defer { quiet.terminate() }
        let pids = [busy.processIdentifier, quiet.processIdentifier]
        _ = await ProcessMeter.shared.read(pids)
        try await Task.sleep(nanoseconds: 500_000_000)
        let used = await ProcessMeter.shared.read(pids)
        let spinning = try XCTUnwrap(used[busy.processIdentifier]), idle = try XCTUnwrap(used[quiet.processIdentifier])
        XCTAssertGreaterThan(spinning.cpu, 60)
        // A virtual machine (CI's macOS runners) reports no energy: the counters come from the hardware.
        if !Self.inVirtualMachine { XCTAssertGreaterThan(spinning.energy, 0.1) }
        XCTAssertLessThan(idle.cpu, 5)
        XCTAssertGreaterThan(spinning.memory, 0)
    }

    static var inVirtualMachine: Bool {
        var on: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &on, &size, nil, 0) == 0 && on == 1
    }

    /// The connections are found on the first reads, and from the third every process with one has a rate.
    func testNetworkRatesArriveByTheThirdRead() async throws {
        var rates = await NetTraffic.shared.read()
        for _ in 0..<3 where rates == nil {
            try await Task.sleep(nanoseconds: 500_000_000)
            rates = await NetTraffic.shared.read()
        }
        XCTAssertNotNil(rates)
        XCTAssertFalse(rates?.isEmpty ?? true)
    }
}
