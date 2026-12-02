import AppKit
import IOKit.ps

/// `gizmate.system`: what happens to the Mac (sleep, lock, apps, disks,
/// displays, power, appearance) as events, and what the Mac is.
enum SystemComponent: WebGizmoComponent {
    static let namespace = "system"

    static let js = """
        system: {
          info: () => post('system.info'),
          on: (type, fn) => {
            if (typeof type === 'function') { fn = type; type = null }
            sub('system', (event) => { if (!type || [].concat(type).includes(event.type)) fn(event) });
          },
        },
    """

    static let docs = """
    // The Mac itself
    system.info(): Promise<{os, model, name, uptime, locked, dark, thermal: 'nominal'|'fair'|'serious'|'critical'}>
    system.on(type?, (event) => void)             // type, or a list of types; leave it out to hear everything:
        // 'sleep' 'wake' 'lock' 'unlock' 'screensaverStart' 'screensaverStop' 'displaySleep' 'displayWake'
        // 'appLaunched' 'appQuit' 'appActivated' {app: {name, bundleID, pid}}
        // 'volumeMounted' 'volumeUnmounted' {path, name}, 'screensChanged', 'powerSource' {source: 'AC'|'Battery', percent},
        // 'appearance' {dark}
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.name == "info" else { throw call.unknown() }
        var model = [CChar](repeating: 0, count: 64), size = model.count
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let thermal: [ProcessInfo.ThermalState: String] = [.nominal: "nominal", .fair: "fair", .serious: "serious", .critical: "critical"]
        return ["os": ProcessInfo.processInfo.operatingSystemVersionString, "model": String(cString: model),
                "name": Host.current().localizedName ?? "", "uptime": Int(ProcessInfo.processInfo.systemUptime),
                "locked": session?["CGSSessionScreenIsLocked"] as? Bool ?? false,
                "dark": UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark",
                "thermal": thermal[ProcessInfo.processInfo.thermalState] ?? "nominal"]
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
    }

    static func send(_ type: String, _ detail: [String: Any] = [:]) {
        var event = detail
        event["type"] = type
        WebGizmos.shared.broadcast("system", event)
    }
}
