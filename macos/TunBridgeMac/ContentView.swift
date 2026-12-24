import SwiftUI
import NetworkExtension

// Palette + layout matched to upstream WG Tunnel desktop (wgtunnel/desktop), ui/theme/Colors.kt
enum WGTheme {
    static let aqua = Color(hex: 0x76BEBD)
    static let offWhite = Color(hex: 0xF2F2F4)
    static let lightGrey = Color(hex: 0xECEDEF)
    static let coolGray = Color(hex: 0x8D9D9F)
    static let plantation = Color(hex: 0x2E3538)
    static let shark = Color(hex: 0x21272A)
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
    @State private var statusObserver: Any?
    private var isConnected: Bool { vpnStatus == .connected }
    private var statusText: String {
        if !status.isEmpty && status != "Connected" && status != "Idle" { return status }
        switch vpnStatus {
        case .connected: return "Connected"
        case .connecting, .reasserting: return "Connecting…"
        default: return "Idle"
        }
    }

    var body: some View {
        Form {
            // Tunnel card — mirrors upstream desktop TunnelsScreen tunnel list item
            Section {
                HStack(spacing: 12) {
                    Circle()
                        .fill(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                        .frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TunBridge").font(.headline)
                        Text(statusText)
                            .font(.caption)
                            .foregroundColor(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                    }
                    Spacer()
                    Button(isConnected ? "Disconnect" : "Connect") {
                        if isConnected {
                            TunnelManager.stop()
                        } else {
                            TunnelManager.start { err in
                                if let err { status = "Error: \(err.localizedDescription)" }
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WGTheme.aqua)
                    Button("Refresh") {
                        TunnelManager.status { s in status = "\(s.rawValue)" }
                        lastEvent = TunnelManager.lastFailoverEvent()
                    }
                }
            } header: {
                Text("Tunnels").font(.title3.bold()).textCase(nil)
            }

            Section("Config (WireGuard/AmneziaWG)") {
                TextEditor(text: $config).frame(minHeight: 160)
                    .font(.system(.caption, design: .monospaced))
                Button("Save") { TunnelManager.saveConfig(config) }
                    .tint(WGTheme.aqua)
            }
            Section("Fail-over + fail-back (optional)") {
                Toggle("Enable fail-over to fallback", isOn: $failoverEnabled)
                    .tint(WGTheme.aqua)
                    .onChange(of: failoverEnabled) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                TextEditor(text: $fallbackConfig).frame(minHeight: 120)
                    .font(.system(.caption, design: .monospaced))
                    .onChange(of: fallbackConfig) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                Text("Fail-back returns to the primary automatically after a 30min hold-down.")
                    .font(.caption)
                Text("Last event: \(lastEvent)").font(.caption)
            }
            Section("Automation settings (on by default)") {
                Toggle("DDNS recovery (re-resolve endpoints)", isOn: $ddnsRecovery)
                    .tint(WGTheme.aqua)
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
        }
        .padding()
        .frame(minWidth: 480, minHeight: 520)
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
        .preferredColorScheme(.dark)
        .onAppear {
            statusObserver = TunnelManager.observeStatus { st in
                vpnStatus = st
                if st == .disconnected || st == .invalid { status = "" }
            }
        }
        .onDisappear { if let o = statusObserver as? Timer { o.invalidate() } }
    }
}
