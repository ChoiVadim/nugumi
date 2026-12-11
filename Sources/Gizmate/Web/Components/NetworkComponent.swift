import CoreWLAN
import Network
import SystemConfiguration

/// `gizmate.network`: the connection the Mac is on (addresses, router, DNS,
/// Wi-Fi, VPNs) from System Configuration, VPNs started and stopped as the
/// menu bar does, and a change event when the network changes.
enum NetworkComponent: WebGizmoComponent {
    static let namespace = "network"

    static let js = """
        network: {
          info: () => post('network.info'),
          vpn: (name, on = true) => post('network.vpn', { name: String(name), on: !!on }),
          on: (fn) => { sub('network', fn); post('network.listen').catch(() => {}); },
        },
    """

    static let docs = """
    // The network
    network.info(): Promise<{online, interface, ip, router, dns: string[], wifi: {ssid?, bssid?, rssi} | null, expensive, vpns: {name, status}[]}>
        // interface: the primary one (en0); wifi.ssid is null unless the person allowed Location for Gizmate (macOS hides it otherwise);
        // vpns: the VPNs in System Settings, status 'connected' | 'connecting' | 'disconnected'. Changing DNS needs an admin password: not here
    network.vpn(name, on?): Promise<true>         // connects or disconnects a VPN from System Settings by its name. Not run in a preview
    network.on((event) => void)                   // {type: 'change', online, interface} when the Mac joins or leaves a network or the route changes
    """

    private static var monitor: NWPathMonitor?

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "info":
            return await info()
        case "vpn":
            let name = call.string("name")
            guard call.acts("\(call.bool("on") == false ? "disconnect" : "connect") the VPN \(name)") else { return true }
            let result = await WebGizmoBridge.exec("/usr/sbin/scutil --nc \(call.bool("on") == false ? "stop" : "start") \"$1\"", args: [name],
                                                   cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 20)
            guard result["code"] as? Int == 0 else {
                throw WebGizmo.Problem("network.vpn: no VPN \(name) in System Settings (network.info().vpns names them)")
            }
            return true
        case "listen":
            guard monitor == nil else { return true }
            let watch = NWPathMonitor()
            watch.pathUpdateHandler = { path in
                let online = path.status == .satisfied, interface = path.availableInterfaces.first?.name ?? ""
                Task { @MainActor in
                    WebGizmos.shared.allInstances.forEach { $0.emit("network", ["type": "change", "online": online, "interface": interface]) }
                }
            }
            watch.start(queue: .global())
            monitor = watch
            return true
        default:
            throw call.unknown()
        }
    }

    private static func info() async -> [String: Any] {
        let store = SCDynamicStoreCreate(nil, "Gizmate" as CFString, nil, nil)
        let ipv4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] ?? [:]
        let dns = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any] ?? [:]
        let primary = ipv4["PrimaryInterface"] as? String ?? ""
        let address = (SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(primary)/IPv4" as CFString) as? [String: Any])?["Addresses"] as? [String]
        var wifi: [String: Any]? = nil
        if let interface = CWWiFiClient.shared().interface(), interface.powerOn() {
            wifi = ["ssid": interface.ssid() ?? NSNull(), "bssid": interface.bssid() ?? NSNull(), "rssi": interface.rssiValue()]
        }
        let path = await withCheckedContinuation { (done: CheckedContinuation<NWPath, Never>) in
            let once = NWPathMonitor()
            once.pathUpdateHandler = { path in once.cancel(); done.resume(returning: path) }
            once.start(queue: .global())
        }
        let list = await WebGizmoBridge.exec("/usr/sbin/scutil --nc list", args: [], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
        // `* (Disconnected)   <uuid> PPP --> L2TP   "Name"   [PPP/L2TP]`
        let vpns: [[String: String]] = (list["stdout"] as? String ?? "").split(separator: "\n").compactMap { line in
            guard let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")"), open < close,
                  let firstQuote = line.firstIndex(of: "\""), let lastQuote = line.lastIndex(of: "\""), firstQuote < lastQuote else { return nil }
            return ["name": String(line[line.index(after: firstQuote)..<lastQuote]), "status": line[line.index(after: open)..<close].lowercased()]
        }
        return ["online": path.status == .satisfied, "interface": primary, "ip": address?.first ?? NSNull(),
                "router": ipv4["Router"] as? String ?? NSNull(), "dns": dns["ServerAddresses"] as? [String] ?? [],
                "wifi": wifi ?? NSNull(), "expensive": path.isExpensive, "vpns": vpns]
    }
}
