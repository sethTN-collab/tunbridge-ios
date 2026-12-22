import Foundation
import NetworkExtension
import Mobile // gomobile framework (package mobile -> Mobile.framework)

class PacketTunnelProvider: NEPacketTunnelProvider {

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
              let config = proto.providerConfiguration?["wgConfig"] as? String,
              let fd = self.tunnelFileDescriptor else {
            completionHandler(nil)
            return
        }
        // gomobile exposes Go func StartTunnel as MobileStartTunnel(config, tunFd)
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
