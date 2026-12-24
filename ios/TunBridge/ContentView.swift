import SwiftUI
import NetworkExtension

// Palette matched to upstream WG Tunnel (wgtunnel/android + wgtunnel/desktop), ui/theme/Color.kt
enum WGTheme {
    static let aqua = Color(hex: 0x76BEBD)        // accent / primary
    static let offWhite = Color(hex: 0xF2F2F4)    // light surface
    static let lightGrey = Color(hex: 0xECEDEF)   // light background
    static let coolGray = Color(hex: 0x8D9D9F)
    static let plantation = Color(hex: 0x2E3538)
    static let balticSea = Color(hex: 0x1C1B1F)   // dark background
    static let healthy = Color(hex: 0x26A69A)
    static let alert = Color(hex: 0xE53935)
    static let warning = Color(hex: 0xFFB300)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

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

    @State private var vpnStatus: NEVPNStatus = .invalid
    @State private var statusObserver: NSObjectProtocol?
    private var isConnected: Bool { vpnStatus == .connected }
    private var statusText: String {
        if !status.isEmpty && status != "Connected" && status != "Idle" { return status } // error text
        switch vpnStatus {
        case .connected: return "Connected"
        case .connecting, .reasserting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        default: return "Idle"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Tunnel card — mirrors upstream TunnelList item: name + status + connect switch
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("TunBridge")
                                .font(.headline)
                            Text(statusText)
                                .font(.caption)
                                .foregroundColor(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { isConnected },
                            set: { on in
                                if on {
                                    TunnelManager.start { err in
                                        if let err { status = "Error: \(err.localizedDescription)" }
                                    }
                                } else {
                                    TunnelManager.stop()
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(WGTheme.aqua)
                    }
                    .listRowBackground(WGTheme.aqua.opacity(0.12))
                } header: {
                    Text("Tunnels")
                        .font(.title3.bold())
                        .textCase(nil)
                }

                Section("Config (WireGuard/AmneziaWG)") {
                    TextEditor(text: $config)
                        .frame(minHeight: 160)
                        .font(.system(.caption, design: .monospaced))
                    Button("Save") { TunnelManager.saveConfig(config) }
                        .foregroundColor(WGTheme.aqua)
                }

                Section("Fail-over (optional)") {
                    Toggle("Enable fail-over to fallback", isOn: $failoverEnabled)
                        .tint(WGTheme.aqua)
                        .onChange(of: failoverEnabled) { TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                    TextEditor(text: $fallbackConfig)
                        .frame(minHeight: 120)
                        .font(.system(.caption, design: .monospaced))
                        .onChange(of: fallbackConfig) { TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                    Text("Last event: \(lastEvent)").font(.caption)
                        .onAppear { lastEvent = TunnelManager.lastFailoverEvent() }
                }

                Section("Automation settings (on by default)") {
                    Toggle("DDNS recovery (re-resolve endpoints)", isOn: $ddnsRecovery)
                        .tint(WGTheme.aqua)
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
            }
            .navigationTitle("Tunnels")
            .onAppear {
                statusObserver = TunnelManager.observeStatus { st in
                    vpnStatus = st
                    if st == .disconnected || st == .invalid { status = "" }
                }
            }
            .onDisappear { if let o = statusObserver { NotificationCenter.default.removeObserver(o) } }
            .toolbarBackground(WGTheme.aqua, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}
