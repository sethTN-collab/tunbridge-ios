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

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
              let config = proto.providerConfiguration?["wgConfig"] as? String,
              let fd = self.tunnelFileDescriptor else {
            completionHandler(nil)
            return
        }
        // gomobile exposes Go func StartTunnel as MobileStartTunnel(config, tunFd, &error) -> Bool
        var goErr: NSError?
        let ok = MobileStartTunnel(config, Int(fd), &goErr)
        if !ok {
            completionHandler(goErr)
            return
        }
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "10.0.0.1")
        settings.ipv4Settings = NEIPv4Settings(addresses: ["10.0.0.2"], subnetMasks: ["255.255.255.0"])
        setTunnelNetworkSettings(settings) { error in
            if error == nil {
                let fallbacks = (proto.providerConfiguration?["wgFallbackConfigs"] as? [String]) ?? []
                let enabled = (proto.providerConfiguration?["failoverEnabled"] as? NSNumber)?.boolValue ?? false
                FailoverCoordinator.shared.start(primaryConfig: config, fallbackConfigs: fallbacks, enabled: enabled)
            }
            completionHandler(error)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        FailoverCoordinator.shared.stop()
        MobileStopTunnel()
        completionHandler()
    }
}
