import SwiftUI

struct ContentView: View {
    @State private var status = "Idle"
    @State private var config = TunnelManager.loadConfig() ?? ""
    @State private var fallbackConfig = TunnelManager.loadFallbackConfig()
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @State private var lastEvent = TunnelManager.lastFailoverEvent()
    // Ben 2026-12-22: user-settable automation variables (all ON/defaults shown)
    @State private var ddnsRecovery = TunnelManager.loadDDNSRecoveryEnabled()
    @State private var maxSwitches = TunnelManager.intSetting("failoverMaxSwitches", 3)
    @State private var windowHours = TunnelManager.intSetting("failoverWindowHours", 6)
    @State private var holdDownMin = TunnelManager.intSetting("failoverHoldDownMinutes", 30)
    @State private var maxAttempts = TunnelManager.intSetting("failoverMaxAttempts", 2)
    @State private var staleSec = TunnelManager.intSetting("failoverStaleThresholdSec", 180)

    var body: some View {
        Form {
            Section("Config (WireGuard/AmneziaWG)") {
                TextEditor(text: $config).frame(minHeight: 160)
                Button("Save") { TunnelManager.saveConfig(config) }
            }
            Section("Fail-over (optional)") {
                Toggle("Enable fail-over to fallback", isOn: $failoverEnabled)
                    .onChange(of: failoverEnabled) { TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                TextEditor(text: $fallbackConfig).frame(minHeight: 120)
                    .onChange(of: fallbackConfig) { TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                Text("Last event: \(lastEvent)").font(.caption)
                    .onAppear { lastEvent = TunnelManager.lastFailoverEvent() }
            }
            Section("Automation settings (on by default)") {
                Toggle("DDNS recovery (re-resolve endpoints)", isOn: $ddnsRecovery)
                    .onChange(of: ddnsRecovery) { TunnelManager.setBoolSetting("ddnsRecoveryEnabled", $0) }
                Stepper("Max fail-overs per window: \(maxSwitches)", value: $maxSwitches, in: 1...10)
                    .onChange(of: maxSwitches) { TunnelManager.setIntSetting("failoverMaxSwitches", $0) }
                Stepper("Budget window (hours): \(windowHours)", value: $windowHours, in: 1...24)
                    .onChange(of: windowHours) { TunnelManager.setIntSetting("failoverWindowHours", $0) }
                Stepper("Fail-back delay (min): \(holdDownMin)", value: $holdDownMin, in: 5...120)
                    .onChange(of: holdDownMin) { TunnelManager.setIntSetting("failoverHoldDownMinutes", $0) }
                Stepper("Max fail-back attempts: \(maxAttempts)", value: $maxAttempts, in: 1...5)
                    .onChange(of: maxAttempts) { TunnelManager.setIntSetting("failoverMaxAttempts", $0) }
                Stepper("Unhealthy after (sec): \(staleSec)", value: $staleSec, in: 60...600)
                    .onChange(of: staleSec) { TunnelManager.setIntSetting("failoverStaleThresholdSec", $0) }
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
