import Foundation
import NetworkExtension
import Darwin
import TunBridgeCore // gomobile framework (named from -o TunBridgeCore.xcframework)

// sys/kern_control.h types are not re-exported by Darwin on iOS, so declare the layout here
// (same approach as wireguard-apple's WireGuardKitC shim, inlined for the extension target).
private struct sockaddr_ctl_t {
    var sc_len: UInt8 = 0
    var sc_family: UInt8 = 0
    var ss_sysaddr: UInt16 = 0
    var sc_id: UInt32 = 0
    var sc_unit: UInt32 = 0
    var sc_reserved: (UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
}
private let AF_SYSTEM: UInt8 = 32
private let CTLIOCGINFO: UInt = 0xC0644E03 // _IOWR('N', 3, struct ctl_info), 64-bit
private let MAX_KCTL_NAME = 96
// ioctl is variadic and unavailable in Swift; shim it
@_silgen_name("ioctl") private func ioctlShim(_ fd: Int32, _ request: UInt, _ arg: UnsafeMutableRawPointer?) -> Int32

// Config data parsed from the Go layer (MobileConfigInfoJSON): resolved peer
// endpoints + allowedIPs. Interface Address/DNS/MTU are parsed from the raw
// config text in Swift (Go's netip.Addr loses the prefix length).
struct PeerInfo: Decodable {
    let endpoint: String
    let allowedIPs: [String]
}
struct ConfigInfo: Decodable {
    let address: [String]
    let dns: [String]
    let mtu: Int
    let peers: [PeerInfo]
}

struct InterfaceConfig {
    var addresses: [String] = [] // with prefix, e.g. "10.0.0.2/24"
    var dns: [String] = []
    var mtu: Int = 1420
    var keepalive: Int = 0 // [Interface] PersistentKeepalive (R3: dead-endpoint signal)
}

func parseInterface(_ config: String) -> InterfaceConfig {
    var result = InterfaceConfig()
    var inInterface = false
    for rawLine in config.split(separator: "\n") {
        // R2-3: .whitespaces does NOT strip \r — CRLF configs silently defeated the
        // old parser. Strip comments too, and APPEND repeated keys (wg-quick
        // multi-line Address style) instead of overwriting.
        var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]).trimmingCharacters(in: .whitespaces) }
        if let semi = line.firstIndex(of: ";") { line = String(line[..<semi]).trimmingCharacters(in: .whitespaces) }
        if line.isEmpty { continue }
        if line.hasPrefix("[") {
            inInterface = line.lowercased() == "[interface]"
            continue
        }
        guard inInterface, let eq = line.firstIndex(of: "=") else { continue }
        let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
        let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case "address":
            result.addresses.append(contentsOf: value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        case "dns":
            result.dns.append(contentsOf: value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        case "mtu":
            result.mtu = Int(value) ?? 1420
        case "persistentkeepalive":
            result.keepalive = Int(value) ?? 0
        default:
            break
        }
    }
    return result
}

/// Bare host from an endpoint string ("1.2.3.4:51820" / "[v6]:51820" / "host:port").
private func hostOnly(_ endpoint: String) -> String {
    if endpoint.hasPrefix("["), let close = endpoint.firstIndex(of: "]") {
        return String(endpoint[endpoint.index(after: endpoint.startIndex)..<close])
    }
    if let colon = endpoint.lastIndex(of: ":"), endpoint[endpoint.startIndex..<colon].contains(".") {
        return String(endpoint[..<colon])
    }
    return endpoint
}

private func v4Mask(prefixLength: Int) -> String {
    let clamped = max(0, min(32, prefixLength))
    let mask = clamped == 0 ? UInt32(0) : UInt32.max << (32 - clamped)
    return "\((mask >> 24) & 0xff).\((mask >> 16) & 0xff).\((mask >> 8) & 0xff).\(mask & 0xff)"
}

private func splitV4(_ cidr: String) -> (String, String)? {
    let parts = cidr.split(separator: "/")
    let addr = String(parts[0])
    let prefix = parts.count > 1 ? Int(parts[1]) ?? 24 : 32
    guard addr.contains(".") else { return nil }
    return (addr, v4Mask(prefixLength: prefix))
}

private func splitV6(_ cidr: String) -> (String, Int)? {
    let parts = cidr.split(separator: "/")
    let addr = String(parts[0])
    let prefix = parts.count > 1 ? Int(parts[1]) ?? 128 : 128
    guard addr.contains(":") else { return nil }
    return (addr, prefix)
}

class PacketTunnelProvider: NEPacketTunnelProvider {

    // The public API does not expose the utun fd; find it by scanning open fds for the
    // utun control socket (same approach as wireguard-apple's WireGuardAdapter).
    private var tunnelFileDescriptor: Int32? {
        let info = UnsafeMutableRawBufferPointer.allocate(byteCount: 4 + MAX_KCTL_NAME, alignment: 4)
        defer { info.deallocate() }
        info.storeBytes(of: UInt32(0), as: UInt32.self) // ctl_id, filled by CTLIOCGINFO
        "com.apple.net.utun_control".withCString { strcpy(info.baseAddress!.advanced(by: 4), $0) }
        var ctlId: UInt32 = 0
        for fd: Int32 in 0...1024 {
            var addr = sockaddr_ctl_t()
            var len = socklen_t(MemoryLayout<sockaddr_ctl_t>.size)
            var ret: Int32 = -1
            withUnsafeMutablePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { ret = getpeername(fd, $0, &len) }
            }
            if ret != 0 || addr.sc_family != AF_SYSTEM { continue }
            if ctlId == 0 {
                ret = ioctlShim(fd, CTLIOCGINFO, info.baseAddress)
                if ret != 0 { continue }
                ctlId = info.load(as: UInt32.self)
            }
            if addr.sc_id == ctlId { return fd }
        }
        return nil
    }

    private func fail(_ code: Int, _ message: String, _ completionHandler: @escaping (Error?) -> Void) {
        // Review C-1/PT-1/F-01: NEVER report success on a failed start. A real
        // error makes NetworkExtension tear the tunnel down and show failure.
        log("FAIL \(code): \(message)")
        // 2026-12-24 (Ben: "no error shown"): sysex runs as root → its NSLog lands in the
        // system log (unreadable headless). Mirror the error to the app-group file log AND
        // shared defaults/keychain so the app UI can display it.
        ConfigStore.save("\(message) (code \(code))", forKey: "lastStartError")
        ConfigStore.sharedDefaults()?.set("\(message) (code \(code))", forKey: "lastStartError")
        completionHandler(NSError(domain: "TunBridge.PacketTunnel", code: code,
                                  userInfo: [NSLocalizedDescriptionKey: message]))
    }

    /// Append a line to the app-group container log (sysex runs as root; unified log needs
    /// sudo to read — this file is readable by the console user over ssh).
    private func log(_ msg: String) {
        NSLog("TunBridge.PacketTunnel: %@", msg)
        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ConfigStore.appGroup) {
            let url = dir.appendingPathComponent("provider.log")
            let line = "\(Date().ISO8601Format()) \(msg)\n"
            if let h = try? FileHandle(forWritingTo: url) {
                try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Builds NE network settings entirely from the config (review H-2/H-3).
    /// R2-2/R2-3/R2-10: FAIL CLOSED — returns nil (start fails visibly) when the
    /// config yields no interface address, no routes, or no DNS servers; IPv6 is
    /// always captured (config v6 address, else a ULA blackhole route) so dual-stack
    /// networks can never bypass the tunnel.
    private func buildSettings(_ config: String) -> NEPacketTunnelNetworkSettings? {
        let iface = parseInterface(config)
        guard let data = MobileConfigInfoJSON(config).data(using: .utf8),
              let info = try? JSONDecoder().decode(ConfigInfo.self, from: data) else {
            return nil
        }
        // Prefer the Swift-parsed addresses (prefix lengths preserved); fall back
        // to the Go-parsed list (prefix lost → /32, /128) if the text parse failed.
        var addresses = iface.addresses
        if addresses.isEmpty {
            addresses = info.address.map { $0.contains(":") ? $0 + "/128" : $0 + "/32" }
        }
        var dnsServers = iface.dns
        if dnsServers.isEmpty { dnsServers = info.dns }
        // Fail closed: no address, no routes, or no DNS must never yield a
        // "connected" tunnel (silent bypass class from round 1).
        guard !addresses.isEmpty else { return nil }
        guard !dnsServers.isEmpty else { return nil }
        guard !info.peers.isEmpty else { return nil } // R3: peer-less config = blackhole "connected"

        let remote = hostOnly(info.peers.first?.endpoint ?? "127.0.0.1")
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: remote)
        settings.mtu = NSNumber(value: iface.mtu > 0 ? iface.mtu : 1420) // R3: MTU=0 must not reach NE

        // IPv4 addressing from the config's [Interface] Address (all of them).
        // R3 (F3-1/N-6/F-3): ALWAYS install ipv4Settings — mirror of the R2-2 v6
        // blackhole. A v6-only-address config gets a TEST-NET dummy address so its
        // v4 routes still land in the utun (dropped by cryptokey routing) instead
        // of letting IPv4 bypass the tunnel in plaintext while UI shows Connected.
        let v4 = addresses.compactMap { splitV4($0) }
        let v4Settings = NEIPv4Settings(
            addresses: v4.isEmpty ? ["192.0.2.1"] : v4.map { $0.0 },
            subnetMasks: v4.isEmpty ? ["255.255.255.255"] : v4.map { $0.1 }
        )

        // Routes from the peers' AllowedIPs; default to full capture if absent.
        var v4Routes: [NEIPv4Route] = []
        var v6Routes: [NEIPv6Route] = []
        for peer in info.peers {
            for ip in peer.allowedIPs {
                if ip.contains(".") {
                    if let (addr, mask) = splitV4(ip) {
                        v4Routes.append(NEIPv4Route(destinationAddress: addr, subnetMask: mask))
                    }
                } else if let (addr, prefix) = splitV6(ip) {
                    v6Routes.append(NEIPv6Route(destinationAddress: addr, networkPrefixLength: NSNumber(value: prefix)))
                }
            }
        }
        if v4Routes.isEmpty {
            v4Routes = [NEIPv4Route(destinationAddress: "0.0.0.0", subnetMask: "0.0.0.0")]
        }
        v4Settings.includedRoutes = v4Routes
        settings.ipv4Settings = v4Settings

        // R2-2: ALWAYS install IPv6 settings. Config v6 address → tunnel it;
        // otherwise a ULA blackhole (::/0 into utun, dropped by the peer) so
        // dual-stack networks cannot bypass the VPN in plaintext.
        let v6 = addresses.compactMap { splitV6($0) }
        if !v6.isEmpty {
            let s = NEIPv6Settings(
                addresses: v6.map { $0.0 },
                networkPrefixLengths: v6.map { NSNumber(value: $0.1) }
            )
            if v6Routes.isEmpty {
                v6Routes = [NEIPv6Route(destinationAddress: "::", networkPrefixLength: 0)]
            }
            s.includedRoutes = v6Routes
            settings.ipv6Settings = s
        } else {
            let s = NEIPv6Settings(addresses: ["fd00::2"], networkPrefixLengths: [128])
            s.includedRoutes = [NEIPv6Route(destinationAddress: "::", networkPrefixLength: 0)]
            settings.ipv6Settings = s
        }
        if v6Routes.isEmpty && v4Routes.isEmpty { return nil } // no routes at all

        // DNS from the config; capture all queries into the tunnel.
        let dns = NEDNSSettings(servers: dnsServers)
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        return settings
    }

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let proto = protocolConfiguration as? NETunnelProviderProtocol else {
            fail(1, "provider configuration missing", completionHandler)
            return
        }
        // Config lives in the Keychain (review H-13); providerConfiguration
        // carries only a reference. Legacy inline keys are still honored.
        let config: String
        if let ref = proto.providerConfiguration?["configRef"] as? String,
           let loaded = ConfigStore.load(ref) {
            config = loaded
        } else if let inline = proto.providerConfiguration?["wgConfig"] as? String, !inline.isEmpty {
            config = inline
        } else {
            fail(2, "no tunnel config found (keychain ref or inline)", completionHandler)
            return
        }
        guard let fd = self.tunnelFileDescriptor else {
            fail(3, "utun file descriptor not found", completionHandler)
            return
        }
        guard let settings = buildSettings(config) else {
            fail(4, "could not build network settings from config", completionHandler)
            return
        }
        // gomobile exposes Go func StartTunnel as MobileStartTunnel(config, tunFd, &error) -> Bool
        log("startTunnel: config \(config.count) chars, fd \(fd)")
        var goErr: NSError?
        let ok = MobileStartTunnel(config, Int(fd), &goErr)
        log("MobileStartTunnel -> \(ok) err=\(goErr?.localizedDescription ?? "none")")
        if !ok {
            completionHandler(goErr ?? NSError(domain: "TunBridge.PacketTunnel", code: 5,
                                               userInfo: [NSLocalizedDescriptionKey: "engine start failed"]))
            return
        }
        log("setTunnelNetworkSettings…")
        setTunnelNetworkSettings(settings) { error in
            self.log("settings applied, error=\(error?.localizedDescription ?? "none")")
            if let error = error {
                // R2-15: the engine is already running — stop it so a retry can
                // start cleanly instead of hitting "tunnel already running".
                MobileStopTunnel()
                completionHandler(error)
                return
            }
            let fallbacks: [String]
            if let ref = proto.providerConfiguration?["fallbackRef"] as? String,
               let loaded = ConfigStore.load(ref), !loaded.isEmpty {
                fallbacks = [loaded]
            } else {
                fallbacks = (proto.providerConfiguration?["wgFallbackConfigs"] as? [String]) ?? []
            }
            let enabled = (proto.providerConfiguration?["failoverEnabled"] as? NSNumber)?.boolValue ?? false
            FailoverCoordinator.shared.start(primaryConfig: config, fallbackConfigs: fallbacks, enabled: enabled)
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        FailoverCoordinator.shared.stop()
        MobileStopTunnel()
        completionHandler()
    }
}
