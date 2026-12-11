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
    system.processes({all?}?): Promise<{pid, ppid, name, command, tty, cpu, memory}[]>   // the person's processes (all: every user's),
        // busiest first: cpu in % of one core, memory in bytes, tty like 'ttys003' for one running in a terminal, else ''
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
            return await processes(all: call.bool("all") == true)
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

    /// ps twice: the fixed columns with the executable last, then the whole command line, joined by pid.
    static func processes(all: Bool) async -> [[String: Any]] {
        let who = all ? "-ax" : "-x -U \(getuid())"
        let columns = await WebGizmoBridge.exec("ps \(who) -o pid=,ppid=,pcpu=,rss=,tty=,comm=", args: [], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
        let lines = await WebGizmoBridge.exec("ps \(who) -o pid=,args=", args: [], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
        var commands: [Int: String] = [:]
        for line in (lines["stdout"] as? String ?? "").split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            if parts.count == 2, let pid = Int(parts[0]) { commands[pid] = String(parts[1]) }
        }
        return (columns["stdout"] as? String ?? "").split(separator: "\n").compactMap { line -> [String: Any]? in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard parts.count == 6, let pid = Int(parts[0]) else { return nil }
            let tty = String(parts[4]) == "??" ? "" : String(parts[4])
            let path = parts[5].trimmingCharacters(in: .whitespaces)
            return ["pid": pid, "ppid": Int(parts[1]) ?? 0, "cpu": Double(parts[2]) ?? 0, "memory": (Int(parts[3]) ?? 0) * 1024,
                    "tty": tty, "name": (path as NSString).lastPathComponent, "command": commands[pid] ?? path]
        }.sorted { ($0["cpu"] as? Double ?? 0) > ($1["cpu"] as? Double ?? 0) }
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
