import Foundation
import IOKit

/// `gizmate.sensors`: temperatures and fans from the System Management
/// Controller, read-only. The SMC's protocol is undocumented but stable; it is
/// what every Mac system monitor reads.
enum SensorsComponent: WebGizmoComponent {
    static let namespace = "sensors"

    static let js = """
        sensors: { read: () => post('sensors.read') },
    """

    static let docs = """
    sensors.read(): Promise<{cpu, gpu, temperatures: [{key, value}], fans: [{index, rpm, min, max}]}>
        // °C; cpu and gpu are averages of their sensors, null on a Mac that reports none
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.name == "read" else { throw call.unknown() }
        return try await Task.detached { try SMC.shared.readings() }.value
    }
}

// The SMC's call struct, field for field as AppleSMC expects it: 80 bytes.
private struct SMCVersion { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
private struct SMCLimits { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, memory: UInt32 = 0 }
private struct SMCKeyInfo {
    var size: UInt32 = 0, type: UInt32 = 0, attributes: UInt8 = 0
    // C pads this struct to 12 bytes; Swift would put the next field right after the 9th.
    var padding: (UInt8, UInt8, UInt8) = (0, 0, 0)
}
private struct SMCParam {
    var key: UInt32 = 0
    var version = SMCVersion()
    var limits = SMCLimits()
    var info = SMCKeyInfo()
    var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
}

final class SMC: @unchecked Sendable {
    static let shared = SMC()
    private var connection: io_connect_t = 0
    private var temperatureKeys: [UInt32]?
    private let lock = NSLock()

    private func open() throws {
        guard connection == 0 else { return }
        guard MemoryLayout<SMCParam>.stride == 80 else { throw WebGizmo.Problem("sensors: SMC struct is \(MemoryLayout<SMCParam>.stride) bytes, not 80") }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        defer { IOObjectRelease(service) }
        guard service != 0, IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else {
            throw WebGizmo.Problem("sensors: this Mac's SMC did not open")
        }
    }

    private func call(_ input: SMCParam) -> SMCParam? {
        var input = input, output = SMCParam(), size = MemoryLayout<SMCParam>.stride
        let result = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCParam>.stride, &output, &size)
        return result == kIOReturnSuccess && output.result == 0 ? output : nil
    }

    private func read(_ key: UInt32) -> (type: String, bytes: [UInt8])? {
        var probe = SMCParam()
        probe.key = key
        probe.command = 9 // key info
        guard let info = call(probe)?.info, info.size > 0, info.size <= 32 else { return nil }
        var request = SMCParam()
        request.key = key
        request.info.size = info.size
        request.command = 5 // read
        guard let reply = call(request) else { return nil }
        let bytes = withUnsafeBytes(of: reply.bytes) { Array($0.prefix(Int(info.size))) }
        return (Self.string(info.type), bytes)
    }

    private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func string(_ code: UInt32) -> String {
        String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }, encoding: .ascii) ?? ""
    }

    /// A reading in the units the type says: floats on Apple silicon, fixed point on Intel.
    private static func value(_ type: String, _ b: [UInt8]) -> Double? {
        switch type {
        case "flt " where b.count >= 4: return Double(Float(bitPattern: UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24))
        case "sp78" where b.count >= 2: return Double(Int16(bitPattern: UInt16(b[0]) << 8 | UInt16(b[1]))) / 256
        case "fpe2" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1])) / 4
        case "ui8 " where b.count >= 1: return Double(b[0])
        case "ui16" where b.count >= 2: return Double(UInt16(b[0]) << 8 | UInt16(b[1]))
        case "ui32" where b.count >= 4: return Double(UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        default: return nil
        }
    }

    private func number(_ key: String) -> Double? {
        read(Self.code(key)).flatMap { Self.value($0.type, $0.bytes) }
    }

    /// Every temperature key, found once by walking the SMC's key list.
    private func temperatures() -> [UInt32] {
        if let temperatureKeys { return temperatureKeys }
        var keys: [UInt32] = []
        let count = Int(number("#KEY") ?? 0)
        for index in 0..<count {
            var request = SMCParam()
            request.command = 8 // key at index
            request.data32 = UInt32(index)
            guard let key = call(request)?.key, Self.string(key).hasPrefix("T"),
                  let reading = read(key), ["flt ", "sp78"].contains(reading.type) else { continue }
            keys.append(key)
        }
        temperatureKeys = keys
        return keys
    }

    func readings() throws -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        try open()
        let temperatures: [(String, Double)] = temperatures().compactMap { key in
            guard let reading = read(key), let value = Self.value(reading.type, reading.bytes), value > 1, value < 130 else { return nil }
            return (Self.string(key), (value * 10).rounded() / 10)
        }
        func average(_ prefixes: [String]) -> Any {
            let values = temperatures.filter { key, _ in prefixes.contains { key.hasPrefix($0) } }.map(\.1)
            return values.isEmpty ? NSNull() : (values.reduce(0, +) / Double(values.count) * 10).rounded() / 10
        }
        let fans: [[String: Any]] = (0..<Int(number("FNum") ?? 0)).map { index in
            ["index": index, "rpm": number("F\(index)Ac") ?? 0, "min": number("F\(index)Mn") ?? 0, "max": number("F\(index)Mx") ?? 0]
        }
        return [
            // Apple silicon: Tp (performance) and Te (efficiency) cores; Intel: TC*.
            "cpu": average(["Tp", "Te", "TC0", "TC1", "TC2", "TC3"]),
            "gpu": average(["Tg", "TG"]),
            "temperatures": temperatures.map { ["key": $0.0, "value": $0.1] },
            "fans": fans,
        ]
    }
}
