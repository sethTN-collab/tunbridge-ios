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
            Section("Fail-over + fail-back (optional)") {
                Toggle("Enable fail-over to fallback", isOn: $failoverEnabled)
                    .onChange(of: failoverEnabled) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                TextEditor(text: $fallbackConfig).frame(minHeight: 120)
                    .onChange(of: fallbackConfig) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                Text("Fail-back returns to the primary automatically after a 30min hold-down.")
                    .font(.caption)
                Text("Last event: \(lastEvent)").font(.caption)
            }
            Section("Automation settings (on by default)") {
                Toggle("DDNS recovery (re-resolve endpoints)", isOn: $ddnsRecovery)
                    .onChange(of: ddnsRecovery) { _ in TunnelManager.setBoolSetting("ddnsRecoveryEnabled", ddnsRecovery) }
                Stepper("Max fail-overs per window: \(maxSwitches)", value: $maxSwitches, in: 1...10)
                    .onChange(of: maxSwitches) { _ in TunnelManager.setIntSetting("failoverMaxSwitches", maxSwitches) }
                Stepper("Budget window (hours): \(windowHours)", value: $windowHours, in: 1...24)
                    .onChange(of: windowHours) { _ in TunnelManager.setIntSetting("failoverWindowHours", windowHours) }
                Stepper("Fail-back delay (min): \(holdDownMin)", value: $holdDownMin, in: 5...120)
                    .onChange(of: holdDownMin) { _ in TunnelManager.setIntSetting("failoverHoldDownMinutes", holdDownMin) }
                Stepper("Max fail-back attempts: \(maxAttempts)", value: $maxAttempts, in: 1...5)
                    .onChange(of: maxAttempts) { _ in TunnelManager.setIntSetting("failoverMaxAttempts", maxAttempts) }
                Stepper("Unhealthy after (sec): \(staleSec)", value: $staleSec, in: 60...600)
                    .onChange(of: staleSec) { _ in TunnelManager.setIntSetting("failoverStaleThresholdSec", staleSec) }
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
