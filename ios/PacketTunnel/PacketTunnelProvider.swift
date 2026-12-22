import Foundation
import NetworkExtension
import Darwin
import WgtunnelCore // gomobile framework (named from -o WgtunnelCore.xcframework)

class PacketTunnelProvider: NEPacketTunnelProvider {

    // The public API does not expose the utun fd; find it by scanning open fds for the
    // utun control socket (same approach as wireguard-apple's WireGuardAdapter).
    private var tunnelFileDescriptor: Int32? {
        var ctlInfo = ctl_info()
        withUnsafeMutablePointer(to: &ctlInfo.ctl_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: $0.pointee)) {
                _ = strcpy($0, "com.apple.net.utun_control")
            }
        }
        for fd: Int32 in 0...1024 {
            var addr = sockaddr_ctl()
            var len = socklen_t(MemoryLayout<sockaddr_ctl>.size)
            let ret = withUnsafeMutablePointer(to: &addr) { ptr in
                getsockopt(fd, SYSPROTO_CONTROL, 2 /* CTLIOCGINFO */, ptr, &len)
            }
            if ret == 0 && addr.sc_id == ctlInfo.ctl_id {
                return fd
            }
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
        // gomobile exposes Go func StartTunnel as MobileStartTunnel (package mobile)
        let err = MobileStartTunnel(config, fd)
        if err != nil {
            completionHandler(err as NSError?)
            return
        }
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "10.0.0.1")
        settings.ipv4Settings = NEIPv4Settings(addresses: ["10.0.0.2"], subnetMasks: ["255.255.255.0"])
        setTunnelNetworkSettings(settings) { error in
            completionHandler(error)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        MobileStopTunnel()
        completionHandler()
    }
}
