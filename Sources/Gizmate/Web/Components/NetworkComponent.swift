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
          services: () => post('network.services'),
          setDNS: (service, servers) => post('network.setDNS', { service: String(service), servers: servers ? [].concat(servers).map(String) : [] }),
          on: (fn) => { sub('network', fn); post('network.listen').catch(() => {}); },
        },
    """

    static let docs = """
    // The network
    network.info(): Promise<{online, interface, ip, router, dns: string[], wifi: {ssid?, bssid?, rssi} | null, expensive, vpns: {name, status}[]}>
        // interface: the primary one (en0); wifi.ssid is null unless the person allowed Location for Gizmate (macOS hides it otherwise);
        // vpns: the VPNs in System Settings, status 'connected' | 'connecting' | 'disconnected'
    network.services(): Promise<{name, enabled, dns: string[]}[]>   // each network service (Wi-Fi, Ethernet...) and the DNS servers set on
        // it; dns is empty when it takes them automatically from the network
    network.setDNS(service, servers | null): Promise<true>   // sets that service's DNS servers (['1.1.1.1', '1.0.0.1']), null for
        // automatic. macOS asks for an administrator's password each time. Not run in a preview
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
        case "services":
            let temp = FileManager.default.temporaryDirectory
            let list = await WebGizmoBridge.exec("/usr/sbin/networksetup -listallnetworkservices", args: [], cwd: temp, stdin: nil, timeout: 10)
            var services: [[String: Any]] = []
            for line in (list["stdout"] as? String ?? "").split(separator: "\n").dropFirst() {
                let disabled = line.hasPrefix("*")
                let name = disabled ? String(line.dropFirst()) : String(line)
                let dns = await WebGizmoBridge.exec("/usr/sbin/networksetup -getdnsservers \"$1\"", args: [name], cwd: temp, stdin: nil, timeout: 10)
                let servers = (dns["stdout"] as? String ?? "").split(separator: "\n").map(String.init).filter { $0.first?.isNumber == true || $0.contains(":") && !$0.contains(" ") }
                services.append(["name": name, "enabled": !disabled, "dns": servers])
            }
            return services
        case "setDNS":
            let service = call.string("service")
            let servers = (call.args["servers"] as? [String] ?? []).filter { !$0.isEmpty }
            guard servers.allSatisfy({ $0.allSatisfy { $0.isHexDigit || $0 == "." || $0 == ":" } }) else {
                throw WebGizmo.Problem("network.setDNS: servers are addresses like 1.1.1.1")
            }
            guard call.acts("set the DNS of \(service)") else { return true }
            let command = "/usr/sbin/networksetup -setdnsservers " + "'" + service.replacingOccurrences(of: "'", with: "'\\''") + "' "
                + (servers.isEmpty ? "empty" : servers.joined(separator: " "))
            let result = await WebGizmoBridge.exec("osascript -e 'on run argv' -e 'do shell script (item 1 of argv) with administrator privileges' -e 'end run' \"$1\"",
                                                   args: [command], cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 300)
            guard result["code"] as? Int == 0 else {
                let error = (result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                throw WebGizmo.Problem(error.contains("-128") ? "network.setDNS: the person cancelled" : "network.setDNS: \(error)")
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
