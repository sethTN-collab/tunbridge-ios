import SwiftUI

struct ContentView: View {
    @State private var status = "Idle"
    @State private var config = TunnelManager.loadConfig() ?? ""
    @State private var fallbackConfig = TunnelManager.loadFallbackConfig()
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @State private var lastEvent = TunnelManager.lastFailoverEvent()

    var body: some View {
        Form {
            Section("Config (WireGuard/AmneziaWG)") {
                TextEditor(text: $config).frame(minHeight: 160)
                Button("Save") { TunnelManager.saveConfig(config) }
            }
            Section("Fail-over + fail-back (optional)") {
                Toggle("Enable fail-over to fallback", isOn: $failoverEnabled)
                    .onChange(of: failoverEnabled) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                TextEditor(text: $fallbackConfig).frame(minHeight: 120)
                    .onChange(of: fallbackConfig) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                Text("Fail-back returns to the primary automatically after a 30min hold-down.")
                    .font(.caption)
                Text("Last event: \(lastEvent)").font(.caption)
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
                    Button("Refresh") {
                        TunnelManager.status { s in status = "\(s.rawValue)" }
                        lastEvent = TunnelManager.lastFailoverEvent()
                    }
                }
            }
        }
        .padding()
        .frame(minWidth: 480, minHeight: 520)
    }
}
