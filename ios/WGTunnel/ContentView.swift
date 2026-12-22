import SwiftUI

struct ContentView: View {
    @State private var status = "Idle"
    @State private var config = TunnelManager.loadConfig() ?? ""

    var body: some View {
        Form {
            Section("Config (WireGuard/AmneziaWG)") {
                TextEditor(text: $config).frame(minHeight: 160)
                Button("Save") { TunnelManager.saveConfig(config) }
            }
            Section("Tunnel") {
                Text("Status: \(status)")
                HStack {
                    Button("Connect") {
                        TunnelManager.start { err in
                            status = err == nil ? "Connected" : "Error: \(err!.localizedDescription)"
                        }
                    }
                    Button("Disconnect") {
                        TunnelManager.stop()
                        status = "Idle"
                    }
                }
            }
        }
    }
}
