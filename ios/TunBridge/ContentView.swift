import SwiftUI
import NetworkExtension

// iOS UI matched to the ANDROID app (wgtunnel-android, ui/screens + ui/navigation):
// bottom TabView with Tunnels / Auto-tunnel / Settings / Support (Android BottomNavbar + Tab),
// Tunnels tab = list of tunnel rows (name + status + switch, Android TunnelList item w/
// SwitchWithDivider), empty state with logo + "Add a tunnel" (EmptyStateHeader), "+" top-right.
// Theme: ui/theme/Color.kt (Aqua 76BEBD primary, BalticSea background, Shark surface).
enum WGTheme {
    static let aqua = Color(hex: 0x76BEBD)        // primary
    static let offWhite = Color(hex: 0xF2F2F4)
    static let lightGrey = Color(hex: 0xECEDEF)
    static let coolGray = Color(hex: 0x8D9D9F)
    static let plantation = Color(hex: 0x2E3538)
    static let shark = Color(hex: 0x21272A)       // surface
    static let balticSea = Color(hex: 0x1C1B1F)   // background
    static let healthy = Color(hex: 0x26A69A)
    static let alert = Color(hex: 0xE53935)
    static let warning = Color(hex: 0xFFB300)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// Shared VPN status (single observer; 2026-12-24: never block the main thread —
// loadAllFromPreferences is slow and the old semaphore froze tab switches).
final class VPNStatusModel: ObservableObject {
    static let shared = VPNStatusModel()
    @Published var status: NEVPNStatus = .invalid
    @Published var lastEvent: String = TunnelManager.lastFailoverEvent()
    private var observer: NSObjectProtocol?
    private init() {
        observer = TunnelManager.observeStatus { st in
            DispatchQueue.main.async {
                self.status = st
                self.lastEvent = TunnelManager.lastFailoverEvent()
            }
        }
    }
}

struct ContentView: View {
    @State private var tab = 0
    @ObservedObject private var vpn = VPNStatusModel.shared

    var body: some View {
        TabView(selection: $tab) {
            TunnelsTab()
                .tabItem { Label("Tunnels", systemImage: "house") }
                .tag(0)
            AutoTunnelTab()
                .tabItem { Label("Auto-tunnel", systemImage: "bolt") }
                .tag(1)
            SettingsTab()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(2)
            SupportTab()
                .tabItem { Label("Support", systemImage: "questionmark.circle") }
                .tag(3)
        }
        .tint(WGTheme.aqua)
    }
}

// MARK: - Tunnels tab (Android TunnelsScreen + TunnelList)

struct TunnelsTab: View {
    @State private var config = TunnelManager.loadConfig() ?? ""
    @State private var status = "Idle"
    @ObservedObject private var vpn = VPNStatusModel.shared
    @State private var showAddMenu = false
    @State private var showEditor = false
    @State private var showDetail = false

    private var isConnected: Bool { vpn.status == .connected }
    private var statusText: String {
        if !status.isEmpty && status != "Connected" && status != "Idle" { return status }
        switch vpn.status {
        case .connected: return "Connected"
        case .connecting, .reasserting: return "Connecting…"
        case .disconnecting: return "Disconnecting…"
        default: return "Idle"
        }
    }
    private var hasConfig: Bool { !config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Group {
                if hasConfig {
                    List {
                        // Tunnel row (Android TunnelList item: dot, name, status, switch w/ divider)
                        Button { showDetail = true } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                                    .frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("TunBridge").font(.headline)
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
                                    }))
                                .labelsHidden()
                                .tint(WGTheme.aqua)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.insetGrouped)
                } else {
                    // Empty state (Android EmptyStateHeader + GettingStarted)
                    VStack(spacing: 16) {
                        Spacer()
                        Circle()
                            .fill(WGTheme.shark)
                            .frame(width: 88, height: 88)
                            .overlay(Image(systemName: "lock.shield").font(.largeTitle).foregroundColor(WGTheme.aqua))
                        Text("No tunnels yet").font(.title2.bold())
                        Text("TunBridge doesn't provide VPN servers. Add a WireGuard config from your VPN provider or your own server.")
                            .font(.subheadline)
                            .foregroundColor(WGTheme.coolGray)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button {
                            showAddMenu = true
                        } label: {
                            Label("Add a tunnel", systemImage: "plus")
                                .font(.headline)
                                .foregroundColor(WGTheme.balticSea)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .background(WGTheme.aqua)
                                .clipShape(Capsule())
                        }
                        .confirmationDialog("Add a tunnel", isPresented: $showAddMenu) {
                            Button("Paste from clipboard") {
                                if let s = UIPasteboard.general.string { config = s; TunnelManager.saveConfig(s) }
                            }
                            Button("Create from scratch") { showEditor = true }
                        }
                        Spacer()
                    }
                }
            }
            .navigationTitle("Tunnels")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button("Paste from clipboard") {
                            if let s = UIPasteboard.general.string { config = s; TunnelManager.saveConfig(s) }
                        }
                        Button("Create from scratch") { showEditor = true }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showEditor) { ConfigEditorSheet(config: $config) }
            .sheet(isPresented: $showDetail) {
                TunnelDetailSheet(config: $config, fallbackConfig: TunnelManager.loadFallbackConfig(), failoverEnabled: TunnelManager.loadFailoverEnabled())
            }
        }
    }
}

// MARK: - Tunnel detail (config editor + fail-over fallback)

struct TunnelDetailSheet: View {
    @Binding var config: String
    let fallbackConfig: String
    let failoverEnabled: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var fallbackDraft: String
    @State private var failoverOn: Bool
    init(config: Binding<String>, fallbackConfig: String, failoverEnabled: Bool) {
        self._config = config
        self.fallbackConfig = fallbackConfig
        self._failoverOn = State(initialValue: failoverEnabled)
        self._fallbackDraft = State(initialValue: fallbackConfig)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Config (WireGuard/AmneziaWG)") {
                    TextEditor(text: $config)
                        .frame(minHeight: 160)
                        .font(.system(.caption, design: .monospaced))
                    Button("Save") { TunnelManager.saveConfig(config) }
                        .foregroundColor(WGTheme.aqua)
                }
                Section("Fail-over + fail-back (optional)") {
                    Toggle("Enable fail-over to fallback", isOn: $failoverOn)
                        .tint(WGTheme.aqua)
                        .onChange(of: failoverOn) { TunnelManager.saveFailover(fallbackDraft, enabled: $0) }
                    TextEditor(text: $fallbackDraft)
                        .frame(minHeight: 120)
                        .font(.system(.caption, design: .monospaced))
                        .onChange(of: fallbackDraft) { TunnelManager.saveFailover($0, enabled: failoverOn) }
                    Text("Fail-back returns to the primary automatically after a hold-down.")
                        .font(.caption)
                        .foregroundColor(WGTheme.coolGray)
                }
            }
            .navigationTitle("TunBridge")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct ConfigEditorSheet: View {
    @Binding var config: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack {
                TextEditor(text: $config)
                    .font(.system(.caption, design: .monospaced))
                    .padding()
            }
            .navigationTitle("Configuration")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { TunnelManager.saveConfig(config); dismiss() }
                }
            }
        }
    }
}

// MARK: - Auto-tunnel tab (Android AutoTunnelScreen → holds our fail-over automation)

struct AutoTunnelTab: View {
    @ObservedObject private var vpn = VPNStatusModel.shared
    // Ben 2026-12-22: app-wide automation settings, on by default, user-settable here
    @State private var ddnsRecovery = TunnelManager.loadDDNSRecoveryEnabled()
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @State private var maxSwitches = TunnelManager.intSetting("failoverMaxSwitches", 3)
    @State private var windowHours = TunnelManager.intSetting("failoverWindowHours", 6)
    @State private var holdDownMin = TunnelManager.intSetting("failoverHoldDownMinutes", 30)
    @State private var maxAttempts = TunnelManager.intSetting("failoverMaxAttempts", 2)
    @State private var staleSec = TunnelManager.intSetting("failoverStaleThresholdSec", 180)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: "info.circle").foregroundColor(WGTheme.aqua)
                        Text(failoverEnabled ? "Fail-over automation is on" : "Fail-over automation is off")
                        Spacer()
                        Button(failoverEnabled ? "Stop" : "Start") {
                            failoverEnabled.toggle()
                            TunnelManager.saveFailover(TunnelManager.loadFallbackConfig(), enabled: failoverEnabled)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(WGTheme.aqua)
                    }
                }
                Section("Automation") {
                    Toggle("Dynamic DNS auto-update", isOn: $ddnsRecovery)
                        .tint(WGTheme.aqua)
                        .onChange(of: ddnsRecovery) { TunnelManager.setBoolSetting("ddnsRecoveryEnabled", $0) }
                    Toggle("Fail-over + fail-back", isOn: $failoverEnabled)
                        .tint(WGTheme.aqua)
                        .onChange(of: failoverEnabled) { TunnelManager.saveFailover(TunnelManager.loadFallbackConfig(), enabled: $0) }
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
                Section {
                    Text("Last event: \(vpn.lastEvent)").font(.caption).foregroundColor(WGTheme.coolGray)
                }
            }
            .navigationTitle("Auto-tunnel")
        }
    }
}

// MARK: - Settings tab

struct SettingsTab: View {
    var body: some View {
        NavigationStack {
            Form {
                Section("App") {
                    Text("TunBridge — family VPN (WireGuard/AmneziaWG) with DDNS recovery, fail-over and fail-back.")
                        .font(.caption)
                    if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                        Text("Version \(v)").font(.caption)
                    }
                }
            }
            .navigationTitle("Settings")
        }
    }
}

// MARK: - Support tab

struct SupportTab: View {
    var body: some View {
        NavigationStack {
            Form {
                Section("Resources") {
                    Link("Read the docs", destination: URL(string: "https://github.com/sethTN/tunbridge-ios")!)
                    Link("Open an issue", destination: URL(string: "https://github.com/sethTN/tunbridge-ios/issues")!)
                }
            }
            .navigationTitle("Support")
        }
    }
}
