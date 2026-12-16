import AppKit
import IOKit.ps

/// `gizmate.system`: what happens to the Mac (sleep, lock, apps, disks,
/// displays, power, appearance) as events, and what the Mac is.
enum SystemComponent: WebGizmoComponent {
    static let namespace = "system"

    static let js = """
        system: {
          info: () => post('system.info'),
          usage: () => post('system.usage'),
          processes: (options = {}) => post('system.processes', options),
          admin: (command) => post('system.admin', { command: String(command) }),
          screenCapture: () => post('system.screenCapture'),
          desktopWidgets: (hidden) => post('system.desktopWidgets', hidden == null ? {} : { hidden: !!hidden }),
          lock: () => post('system.lock'),
          idle: () => post('system.idle'),
          on: (type, fn) => {
            if (typeof type === 'function') { fn = type; type = null }
            sub('system', (event) => { if (!type || [].concat(type).includes(event.type)) fn(event) });
          },
        },
    """

    static let docs = """
    // The Mac itself
    system.info(): Promise<{os, version, build, model, modelName, chip, memory, serial, name, uptime, locked, dark, thermal: 'nominal'|'fair'|'serious'|'critical'}>
        // model: Mac16,5; modelName: MacBook Pro (16-inch, 2024); chip: Apple M4 Max; memory in bytes
    system.processes({all?, network?}?): Promise<{pid, ppid, name, command, tty, cpu, memory, energy, diskRead, diskWrite, netIn?, netOut?}[]>
        // the person's processes (all: every user's), busiest first, tty like 'ttys003' for one running in a terminal, else ''.
        // Measured since the last call (over ¼ s on the first): cpu in % of one core, energy in watts, diskRead and diskWrite
        // in bytes a second; memory in bytes as Activity Monitor counts it. network: true adds netIn and netOut in bytes a
        // second, null on the first two reads while it finds the connections. Another user's process (all) gives cpu and
        // memory only, null for the rest
    system.usage(): Promise<{cpu, cores, memory: {total, used, app, wired, compressed, cached, swap, pressure: 'normal'|'warning'|'critical'}}>
        // cpu 0–1 over all cores since the last call (the last ¼ s on the first); memory in bytes, counted as Activity Monitor does
    system.admin(command): Promise<string>        // a shell command that needs an administrator (DNS servers, pmset, a system
        // folder): macOS's own password window asks, every time; resolves with its output, rejects if they cancel. Not in a preview
    system.screenCapture(): Promise<{active}>    // whether some app is recording or sharing the screen right now (a Zoom or Meet
        // share, a recorder): macOS's own privacy indicator, read from the menu bar. Also the 'screenCapture' event below
    system.desktopWidgets(hidden?): Promise<{hidden, stageManagerHidden}>   // the widgets on the desktop: hidden true or false sets it, as
        // System Settings › Desktop & Dock › Show Widgets does (both the desktop and Stage Manager); leave it out to read it
    system.lock()                                 // locks the screen now
    system.idle(): Promise<number>                // seconds since the last key, click or pointer move
    system.on(type?, (event) => void)             // type, or a list of types; leave it out to hear everything:
        // 'sleep' 'wake' 'lock' 'unlock' 'screensaverStart' 'screensaverStop' 'displaySleep' 'displayWake'
        // 'appLaunched' 'appQuit' 'appActivated' {app: {name, bundleID, pid}}
        // 'volumeMounted' 'volumeUnmounted' {path, name}, 'screensChanged', 'spaceChanged' (another desktop), 'powerSource' {source: 'AC'|'Battery', percent},
        // 'appearance' {dark}, 'screenCapture' {active} when a screen share or recording starts or stops (checked every 2 s)
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "idle":
            // ~0 as the event type is kCGAnyInputEventType: any key, click, scroll or move.
            return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
        case "usage":
            return await Task.detached { Usage.read() }.value
        case "lock":
            guard call.acts("lock the screen") else { return true }
            typealias Lock = @convention(c) () -> Void
            let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY)
            guard let symbol = dlsym(login, "SACLockScreenImmediate") else { throw WebGizmo.Problem("system.lock: this macOS has no way to lock from an app") }
            unsafeBitCast(symbol, to: Lock.self)()
            return true
        case "admin":
            let command = call.string("command")
            guard call.acts("run as administrator: \(command)") else { return "" }
            let result = await WebGizmoBridge.exec("osascript -e 'on run argv' -e 'do shell script (item 1 of argv) with administrator privileges' -e 'end run' \"$1\"",
                                                   args: [command], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 300)
            guard result["code"] as? Int == 0 else {
                let error = (result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                throw WebGizmo.Problem(error.contains("-128") ? "system.admin: the person cancelled" : "system.admin: \(error)")
            }
            return (result["stdout"] as? String ?? "").trimmingCharacters(in: .newlines)
        case "desktopWidgets":
            let domain = "com.apple.WindowManager" as CFString
            if let hidden = call.bool("hidden") {
                guard call.acts("\(hidden ? "hide" : "show") the desktop widgets") else { return ["hidden": hidden] }
                for key in ["StandardHideWidgets", "StageManagerHideWidgets"] {
                    CFPreferencesSetAppValue(key as CFString, hidden as CFBoolean, domain)
                }
                CFPreferencesAppSynchronize(domain)
            }
            func read(_ key: String) -> Bool { CFPreferencesCopyAppValue(key as CFString, domain) as? Bool ?? false }
            return ["hidden": read("StandardHideWidgets"), "stageManagerHidden": read("StageManagerHideWidgets")]
        case "screenCapture":
            return ["active": ScreenCaptureIndicator.isOn()]
        case "processes":
            return await processes(all: call.bool("all") == true, network: call.bool("network") == true)
        case "info":
            break
        default:
            throw call.unknown()
        }
        var model = [CChar](repeating: 0, count: 64), size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let thermal: [ProcessInfo.ThermalState: String] = [.nominal: "nominal", .fair: "fair", .serious: "serious", .critical: "critical"]
        var chip = [CChar](repeating: 0, count: 128), chipSize = chip.count
        sysctlbyname("machdep.cpu.brand_string", &chip, &chipSize, nil, 0)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var build = [CChar](repeating: 0, count: 32), buildSize = build.count
        sysctlbyname("kern.osversion", &build, &buildSize, nil, 0)
        return ["os": ProcessInfo.processInfo.operatingSystemVersionString, "model": String(cString: model),
                "version": "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)", "build": String(cString: build),
                "modelName": platform("product-name") ?? String(cString: model), "chip": String(cString: chip),
                "memory": ProcessInfo.processInfo.physicalMemory, "serial": platform("IOPlatformSerialNumber") ?? "",
                "name": Host.current().localizedName ?? "", "uptime": Int(ProcessInfo.processInfo.systemUptime),
                "locked": session?["CGSSessionScreenIsLocked"] as? Bool ?? false,
                "dark": UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark",
                "thermal": thermal[ProcessInfo.processInfo.thermalState] ?? "nominal"]
    }
}

extension SystemComponent {
    /// A property of the Mac's platform device: its serial number, its marketing name.
    static func platform(_ key: String) -> String? {
        // The marketing name is on the device tree's product node; the serial on the platform device.
        let device = key == "product-name" ? IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
            : IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(device) }
        guard device != 0, let value = IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else { return nil }
        if let text = value as? String { return text }
        if let data = value as? Data { return String(decoding: data, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0")) }
        return nil
    }

    /// ps twice for the list: the fixed columns with the executable last, then the whole command line, joined by pid.
    /// Then each process's own counters (`ProcessMeter`) for what it used since the last call, and `NetTraffic` for
    /// its network when asked. A process closed to us (another user's) keeps ps's CPU and resident memory.
    static func processes(all: Bool, network: Bool = false) async -> [[String: Any]] {
        let who = all ? "-ax" : "-x -U \(getuid())"
        let columns = await WebGizmoBridge.exec("ps \(who) -o pid=,ppid=,pcpu=,rss=,tty=,comm=", args: [], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
        let lines = await WebGizmoBridge.exec("ps \(who) -o pid=,args=", args: [], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
        var commands: [Int: String] = [:]
        for line in (lines["stdout"] as? String ?? "").split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            if parts.count == 2, let pid = Int(parts[0]) { commands[pid] = String(parts[1]) }
        }
        let rows = (columns["stdout"] as? String ?? "").split(separator: "\n").compactMap { line -> [String: Any]? in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard parts.count == 6, let pid = Int(parts[0]) else { return nil }
            let tty = String(parts[4]) == "??" ? "" : String(parts[4])
            let path = parts[5].trimmingCharacters(in: .whitespaces)
            return ["pid": pid, "ppid": Int(parts[1]) ?? 0, "cpu": Double(parts[2]) ?? 0, "memory": (Int(parts[3]) ?? 0) * 1024,
                    "tty": tty, "name": (path as NSString).lastPathComponent, "command": commands[pid] ?? path,
                    "energy": NSNull(), "diskRead": NSNull(), "diskWrite": NSNull()]
        }
        let used = await ProcessMeter.shared.read(rows.compactMap { ($0["pid"] as? Int).map(Int32.init) })
        let net = network ? await NetTraffic.shared.read() : nil
        return rows.map { row in
            var row = row
            let pid = Int32(row["pid"] as? Int ?? 0)
            if let u = used[pid] {
                row["cpu"] = u.cpu; row["memory"] = Int(u.memory); row["energy"] = u.energy
                row["diskRead"] = u.read; row["diskWrite"] = u.written
            }
            if network {
                let traffic = net?[pid]
                row["netIn"] = net == nil ? NSNull() : traffic?.in ?? 0
                row["netOut"] = net == nil ? NSNull() : traffic?.out ?? 0
            }
            return row
        }.sorted { ($0["cpu"] as? Double ?? 0) > ($1["cpu"] as? Double ?? 0) }
    }
}

/// What each process used between two reads, from its own counters (`proc_pid_rusage`, open for the person's own
/// processes without root): CPU time, energy (macOS's per-process estimate, in nanojoules), bytes read and written,
/// and its memory footprint, the figure Activity Monitor shows. A first read, or one after a minute, measures over ¼ s.
actor ProcessMeter {
    static let shared = ProcessMeter()
    struct Used: Sendable { let cpu: Double, energy: Double, read: Double, written: Double, memory: UInt64 }
    private struct Counters { var at: UInt64, cpu: UInt64, energy: UInt64, read: UInt64, written: UInt64, memory: UInt64 }
    private var last: [Int32: Counters] = [:]
    private var lastAt: UInt64 = 0
    private static let tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) }()

    private static func counters(_ pid: Int32, at now: UInt64) -> Counters? {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        guard status == 0 else { return nil }
        return Counters(at: now, cpu: UInt64(Double(info.ri_user_time + info.ri_system_time) * tick), energy: info.ri_energy_nj,
                        read: info.ri_diskio_bytesread, written: info.ri_diskio_byteswritten, memory: info.ri_phys_footprint)
    }

    func read(_ pids: [Int32]) async -> [Int32: Used] {
        if last.isEmpty || clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - lastAt > 60_000_000_000 {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            last = Dictionary(uniqueKeysWithValues: pids.compactMap { pid in Self.counters(pid, at: start).map { (pid, $0) } })
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        var next: [Int32: Counters] = [:], out: [Int32: Used] = [:]
        for pid in pids {
            guard let c = Self.counters(pid, at: now) else { continue }
            next[pid] = c
            // A process born since the last read counts from nothing, and a reused pid whose counters went back starts over.
            var p = last[pid] ?? Counters(at: lastAt, cpu: 0, energy: 0, read: 0, written: 0, memory: 0)
            if c.cpu < p.cpu || c.energy < p.energy || c.read < p.read || c.written < p.written { p = Counters(at: lastAt, cpu: 0, energy: 0, read: 0, written: 0, memory: 0) }
            let dt = max(Double(now &- p.at) / 1e9, 0.05)
            out[pid] = Used(cpu: Double(c.cpu - p.cpu) / 1e9 / dt * 100, energy: Double(c.energy - p.energy) / 1e9 / dt,
                            read: Double(c.read - p.read) / dt, written: Double(c.written - p.written) / dt, memory: c.memory)
        }
        last = next
        lastAt = now
        return out
    }
}

/// Each process's network traffic, from the kernel's per-connection byte counts through NetworkStatistics, the private
/// framework nettop and Activity Monitor read. Not nettop itself: on a Mac with a few hundred connections it took one
/// and a half cores to report them; asking the framework directly takes about 1%. Opened on the first read and closed a
/// minute after the last; a rate is the change in a process's totals between two reads. Without the framework (a
/// future macOS that drops it) every read is nil and the network figures stay null.
final class NetTraffic: @unchecked Sendable {
    static let shared = NetTraffic()
    private typealias SourceBlock = @convention(block) (OpaquePointer?, UnsafeRawPointer?) -> Void
    private typealias DictBlock = @convention(block) (CFDictionary?) -> Void
    private typealias VoidBlock = @convention(block) () -> Void

    /// The framework's C functions and the keys of its dictionaries, looked up once.
    private struct API {
        let create: @convention(c) (CFAllocator?, DispatchQueue, SourceBlock) -> OpaquePointer?
        let destroy: @convention(c) (OpaquePointer?) -> Void
        let addTCP, addUDP: @convention(c) (OpaquePointer?) -> Void
        let setDescription, setCounts: @convention(c) (OpaquePointer?, DictBlock) -> Void
        let setRemoved: @convention(c) (OpaquePointer?, VoidBlock) -> Void
        let queryDescriptions, queryCounts: @convention(c) (OpaquePointer?, VoidBlock) -> Void
        let pid, received, sent: String

        init?() {
            guard let lib = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_NOW) else { return nil }
            func fn<T>(_ name: String, _: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
            func key(_ name: String) -> String? { dlsym(lib, name).map { $0.assumingMemoryBound(to: CFString.self).pointee as String } }
            guard let create = fn("NStatManagerCreate", (@convention(c) (CFAllocator?, DispatchQueue, SourceBlock) -> OpaquePointer?).self),
                  let destroy = fn("NStatManagerDestroy", (@convention(c) (OpaquePointer?) -> Void).self),
                  let addTCP = fn("NStatManagerAddAllTCP", (@convention(c) (OpaquePointer?) -> Void).self),
                  let addUDP = fn("NStatManagerAddAllUDP", (@convention(c) (OpaquePointer?) -> Void).self),
                  let setDescription = fn("NStatSourceSetDescriptionBlock", (@convention(c) (OpaquePointer?, DictBlock) -> Void).self),
                  let setCounts = fn("NStatSourceSetCountsBlock", (@convention(c) (OpaquePointer?, DictBlock) -> Void).self),
                  let setRemoved = fn("NStatSourceSetRemovedBlock", (@convention(c) (OpaquePointer?, VoidBlock) -> Void).self),
                  let queryDescriptions = fn("NStatManagerQueryAllSourcesDescriptions", (@convention(c) (OpaquePointer?, VoidBlock) -> Void).self),
                  let queryCounts = fn("NStatManagerQueryAllSources", (@convention(c) (OpaquePointer?, VoidBlock) -> Void).self),
                  let pid = key("kNStatSrcKeyPID"), let received = key("kNStatSrcKeyRxBytes"), let sent = key("kNStatSrcKeyTxBytes")
            else { return nil }
            (self.create, self.destroy, self.addTCP, self.addUDP) = (create, destroy, addTCP, addUDP)
            (self.setDescription, self.setCounts, self.setRemoved) = (setDescription, setCounts, setRemoved)
            (self.queryDescriptions, self.queryCounts, self.pid, self.received, self.sent) = (queryDescriptions, queryCounts, pid, received, sent)
        }
    }

    private static let api = API()
    /// Everything below lives on this queue, which the framework also calls back on.
    private let queue = DispatchQueue(label: "gizmate.net-traffic")
    private var manager: OpaquePointer?
    private var owner: [OpaquePointer: Int32] = [:], bytes: [OpaquePointer: (UInt64, UInt64)] = [:]
    private var last: (at: Date, totals: [Int32: (UInt64, UInt64)])?
    private var closing: DispatchWorkItem?

    /// pid to bytes a second in and out since the last read; nil on the first two reads, while connections are found.
    func read() async -> [Int32: (in: Double, out: Double)]? {
        guard let api = Self.api else { return nil }
        return await withCheckedContinuation { done in
            queue.async { [self] in
                if manager == nil { open(api) }
                closing?.cancel()
                let close = DispatchWorkItem { [weak self] in self?.close(api) }
                closing = close
                queue.asyncAfter(deadline: .now() + 60, execute: close)
                let counted: VoidBlock = { [self] in done.resume(returning: rates()) }
                let described: VoidBlock = { [self] in api.queryCounts(manager, counted) }
                api.queryDescriptions(manager, described)
            }
        }
    }

    private func open(_ api: API) {
        let added: SourceBlock = { [weak self] source, _ in
            guard let self, let source else { return }
            let described: DictBlock = { info in
                if let pid = (info as? [String: Any])?[api.pid] as? Int { self.owner[source] = Int32(pid) }
            }
            let counted: DictBlock = { info in
                guard let info = info as? [String: Any] else { return }
                self.bytes[source] = (UInt64(info[api.received] as? Int ?? 0), UInt64(info[api.sent] as? Int ?? 0))
            }
            let removed: VoidBlock = { self.owner[source] = nil; self.bytes[source] = nil }
            api.setDescription(source, described)
            api.setCounts(source, counted)
            api.setRemoved(source, removed)
        }
        manager = api.create(nil, queue, added)
        api.addTCP(manager)
        api.addUDP(manager)
    }

    private func close(_ api: API) {
        api.destroy(manager)
        (manager, owner, bytes, last) = (nil, [:], [:], nil)
    }

    /// Each process's totals now against the last read's. A connection that closed takes its bytes out of its process's
    /// total, so a total can go down: that reads as nothing moved, not as a negative rate.
    private func rates() -> [Int32: (in: Double, out: Double)]? {
        var totals: [Int32: (UInt64, UInt64)] = [:]
        for (source, count) in bytes {
            guard let pid = owner[source] else { continue }
            let sum = totals[pid] ?? (0, 0)
            totals[pid] = (sum.0 + count.0, sum.1 + count.1)
        }
        let now = Date()
        defer { last = (now, totals) }
        guard let last, !last.totals.isEmpty, now.timeIntervalSince(last.at) > 0.2 else { return nil }
        let dt = now.timeIntervalSince(last.at)
        return totals.reduce(into: [:]) { out, entry in
            let before = last.totals[entry.key] ?? entry.value
            out[entry.key] = (in: Double(entry.value.0 &- min(before.0, entry.value.0)) / dt,
                              out: Double(entry.value.1 &- min(before.1, entry.value.1)) / dt)
        }
    }
}

/// Listens once for the whole app and tells every page that asked
/// (`gizmate.system.on`) what happened.
@MainActor
final class SystemEventsHub {
    static let shared = SystemEventsHub()
    private var started = false
    private var powerSource: CFRunLoopSource?

    func start() {
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        let plain: [(Notification.Name, String)] = [
            (NSWorkspace.willSleepNotification, "sleep"), (NSWorkspace.didWakeNotification, "wake"),
            (NSWorkspace.screensDidSleepNotification, "displaySleep"), (NSWorkspace.screensDidWakeNotification, "displayWake"),
        ]
        for (name, type) in plain {
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Self.send(type) }
            }
        }
        let apps: [(Notification.Name, String)] = [
            (NSWorkspace.didLaunchApplicationNotification, "appLaunched"), (NSWorkspace.didTerminateApplicationNotification, "appQuit"),
            (NSWorkspace.didActivateApplicationNotification, "appActivated"),
        ]
        for (name, type) in apps {
            workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let info: [String: Any] = ["name": app?.localizedName ?? "", "bundleID": app?.bundleIdentifier ?? "", "pid": Int(app?.processIdentifier ?? 0)]
                MainActor.assumeIsolated { Self.send(type, ["app": info]) }
            }
        }
        for (name, type) in [(NSWorkspace.didMountNotification, "volumeMounted"), (NSWorkspace.didUnmountNotification, "volumeUnmounted")] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
                let detail: [String: Any] = ["path": url?.path ?? "", "name": note.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String ?? ""]
                MainActor.assumeIsolated { Self.send(type, detail) }
            }
        }
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.send("spaceChanged") }
        }
        let distributed = DistributedNotificationCenter.default()
        let posted: [(String, String)] = [
            ("com.apple.screenIsLocked", "lock"), ("com.apple.screenIsUnlocked", "unlock"),
            ("com.apple.screensaver.didstart", "screensaverStart"), ("com.apple.screensaver.didstop", "screensaverStop"),
        ]
        for (name, type) in posted {
            distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Self.send(type) }
            }
        }
        distributed.addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.send("appearance", ["dark": UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"]) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                DisplayComponent.applyDims()
                Self.send("screensChanged")
            }
        }
        let source = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { SystemEventsHub.send("powerSource", PowerComponent.sourceInfo()) } }
        }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSource = source
        // No notification says a screen share started; the menu bar's privacy indicator does, so it is read every 2 s.
        var capturing = ScreenCaptureIndicator.isOn()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = ScreenCaptureIndicator.isOn()
                guard now != capturing else { return }
                capturing = now
                Self.send("screenCapture", ["active": now])
            }
        }
    }

    static func send(_ type: String, _ detail: [String: Any] = [:]) {
        var event = detail
        event["type"] = type
        WebGizmos.shared.broadcast("system", event)
    }
}

/// CPU load and memory as Activity Monitor counts them.
enum Usage {
    nonisolated(unsafe) private static var lastTicks: (busy: UInt64, total: UInt64, at: Date)?
    private static let lock = NSLock()

    private static func ticks() -> (busy: UInt64, total: UInt64) {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        let (user, system, idle, nice) = (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1), UInt64(info.cpu_ticks.2), UInt64(info.cpu_ticks.3))
        return (user + system + nice, user + system + idle + nice)
    }

    static func read() -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        // A delta needs two readings: the last call's if it is recent, else one a quarter second ago.
        let previous: (busy: UInt64, total: UInt64)
        if let last = lastTicks, Date().timeIntervalSince(last.at) < 60 { previous = (last.busy, last.total) } else { previous = ticks(); usleep(250_000) }
        let now = ticks()
        lastTicks = (now.busy, now.total, Date())
        let total = now.total &- previous.total
        let cpu = total == 0 ? 0 : Double(now.busy &- previous.busy) / Double(total)
        return ["cpu": min(1, max(0, cpu)), "cores": ProcessInfo.processInfo.activeProcessorCount, "memory": memory()]
    }

    private static func memory() -> [String: Any] {
        var stats = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        _ = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        let page = UInt64(vm_kernel_page_size)
        let app = (UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count)) * page
        let wired = UInt64(stats.wire_count) * page, compressed = UInt64(stats.compressor_page_count) * page
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        var level: Int32 = 1, levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)
        return ["total": ProcessInfo.processInfo.physicalMemory, "used": app + wired + compressed, "app": app, "wired": wired,
                "compressed": compressed, "cached": (UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * page,
                "swap": swap.xsu_used, "pressure": level >= 4 ? "critical" : level >= 2 ? "warning" : "normal"]
    }
}

/// macOS's screen recording indicator: Control Center's menu bar item reads
/// "Control Center, Screen Recording is in use" while any app captures the
/// screen. Matched against Control Center's own words for it in every
/// language, so a Russian or Korean menu bar is read too.
@MainActor
enum ScreenCaptureIndicator {
    private static let words: [String] = {
        let table = "/System/Library/CoreServices/ControlCenter.app/Contents/Resources/SensorIndicators.loctable"
        guard let all = NSDictionary(contentsOfFile: table) as? [String: [String: Any]] else { return ["Screen Recording"] }
        let keys = ["Screen Recording", "Screen & System Audio Recording"]
        return Array(Set(all.values.flatMap { language in keys.compactMap { language[$0] as? String } })).filter { !$0.isEmpty }
    }()

    static func isOn() -> Bool {
        guard let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first else { return false }
        let app = AXUIElementCreateApplication(center.processIdentifier)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { return false }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return false }
        return items.contains { item in
            var identifier: CFTypeRef?, description: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &identifier)
            guard identifier as? String == "com.apple.menuextra.controlcenter" else { return false }
            AXUIElementCopyAttributeValue(item, kAXDescriptionAttribute as CFString, &description)
            let text = description as? String ?? ""
            return words.contains { text.contains($0) }
        }
    }
}
