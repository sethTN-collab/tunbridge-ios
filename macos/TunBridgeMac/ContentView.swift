import SwiftUI
import NetworkExtension

// Layout matched to upstream WG Tunnel desktop (wgtunnel-desktop, composeApp):
// left 88dp nav rail (Tunnels / Auto-tunnel / Settings / Support), main area with
// large title + "+" add menu, tunnel cards with inline switch, centered empty state
// (logo circle, "No tunnels yet", aqua "+ Add a tunnel" pill, getting-started link).
// ui/theme/Colors.kt palette.
enum WGTheme {
    static let aqua = Color(hex: 0x76BEBD)
    static let offWhite = Color(hex: 0xF2F2F4)
    static let lightGrey = Color(hex: 0xECEDEF)
    static let coolGray = Color(hex: 0x8D9D9F)
    static let plantation = Color(hex: 0x2E3538)
    static let shark = Color(hex: 0x21272A)
    static let balticSea = Color(hex: 0x1C1B1F)   // dark background
    static let deepShark = Color(hex: 0x1A1F21)
    static let healthy = Color(hex: 0x26A69A)
    static let alert = Color(hex: 0xE53935)
    static let warning = Color(hex: 0xFFB300)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private enum Tab: String, CaseIterable, Identifiable {
    case tunnels, failover, settings, support
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tunnels: return "Tunnels"
        case .failover: return "Fail-over"
        case .settings: return "Settings"
        case .support: return "Support"
        }
    }
    var icon: String {
        switch self {
        case .tunnels: return "house"
        case .failover: return "bolt"
        case .settings: return "gearshape"
        case .support: return "questionmark.circle"
        }
    }
}

struct ContentView: View {
    @State private var tab: Tab = .tunnels

    var body: some View {
        HStack(spacing: 0) {
            // Nav rail (upstream: 88dp WideNavigationRail, App.kt)
            VStack(spacing: 16) {
                Image(systemName: "line.3.horizontal")
                    .foregroundColor(WGTheme.coolGray)
                    .padding(.top, 14)
                ForEach(Tab.allCases) { t in
                    VStack(spacing: 4) {
                        Image(systemName: t.icon)
                            .font(.title2)
                            .foregroundColor(tab == t ? WGTheme.aqua : WGTheme.coolGray)
                            .frame(width: 36, height: 36)
                            .background(tab == t ? WGTheme.aqua.opacity(0.15) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        Text(t.title)
                            .font(.caption2)
                            .foregroundColor(tab == t ? WGTheme.offWhite : WGTheme.coolGray)
                    }
                    .frame(width: 88)
                    .contentShape(Rectangle())
                    .onTapGesture { tab = t }
                }
                Spacer()
            }
            .background(WGTheme.shark)

            Divider()

            switch tab {
            case .tunnels: TunnelsTab()
            case .failover: FailoverTab()
            case .settings: SettingsTab()
            case .support: SupportTab()
            }
        }
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Tunnels tab

struct TunnelsTab: View {
    @State private var config = TunnelManager.loadConfig() ?? ""
    @State private var status = "Idle"
    @State private var vpnStatus: NEVPNStatus = .invalid
    @State private var statusObserver: Any?
    @State private var lastEvent = TunnelManager.lastFailoverEvent()
    @State private var showAddMenu = false
    @State private var showImporter = false
    @State private var showDetail = false
    @State private var editorDraft = ""

    private var isConnected: Bool { vpnStatus == .connected }
    private var statusText: String {
        if !status.isEmpty && status != "Connected" && status != "Idle" { return status }
        switch vpnStatus {
        case .connected: return "Connected"
        case .connecting, .reasserting: return "Connecting…"
        default: return "Idle"
        }
    }
    private var hasConfig: Bool { !config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar (upstream TopAppBar: title left, "+" action right)
            HStack {
                Text("Tunnels").font(.largeTitle.bold())
                Spacer()
                Menu {
                    Button("Import from file") { showImporter = true }
                    Button("Import from clipboard") {
                        if let s = NSPasteboard.general.string(forType: .string) { config = s; TunnelManager.saveConfig(s) }
                    }
                    Button("Create from scratch") { editorDraft = ""; showDetail = true }
                } label: {
                    Image(systemName: "plus")
                        .font(.title2)
                        .foregroundColor(WGTheme.aqua)
                        .frame(width: 32, height: 32)
                }
                .menuStyle(.borderlessButton)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            if hasConfig {
                ScrollView {
                    VStack(spacing: 12) {
                        // Tunnel card (upstream TunnelList row: status dot, name, status, switch)
                        Button { showDetail = true } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                                    .frame(width: 12, height: 12)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("TunBridge").font(.headline).foregroundColor(WGTheme.offWhite)
                                    Text(statusText)
                                        .font(.caption)
                                        .foregroundColor(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { isConnected },
                                    set: { on in
                                        if on { TunnelManager.start { err in if let err { status = "Error: \(err.localizedDescription)" } } }
                                        else { TunnelManager.stop() }
                                    }
                                ))
                                .labelsHidden()
                                .tint(WGTheme.aqua)
                                .onTapGesture {} // let the row button win
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(WGTheme.shark)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 24)

                        Text("Last event: \(lastEvent)")
                            .font(.caption)
                            .foregroundColor(WGTheme.coolGray)
                    }
                    .padding(.top, 8)
                }
            } else {
                // Empty state (upstream GettingStartedSection)
                Spacer()
                VStack(spacing: 14) {
                    Circle()
                        .fill(WGTheme.shark)
                        .frame(width: 88, height: 88)
                        .overlay(Image(systemName: "lock.shield").font(.largeTitle).foregroundColor(WGTheme.aqua))
                    Text("No tunnels yet").font(.title2.bold())
                    Text("TunBridge doesn't provide VPN servers. Add a WireGuard config from your VPN provider or your own server.")
                        .font(.subheadline)
                        .foregroundColor(WGTheme.coolGray)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                    Menu {
                        Button("Import from file") { showImporter = true }
                        Button("Import from clipboard") {
                            if let s = NSPasteboard.general.string(forType: .string) { config = s; TunnelManager.saveConfig(s) }
                        }
                        Button("Create from scratch") { editorDraft = ""; showDetail = true }
                    } label: {
                        Label("Add a tunnel", systemImage: "plus")
                            .font(.headline)
                            .foregroundColor(WGTheme.balticSea)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(WGTheme.aqua)
                            .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    Button("Getting started guide") {
                        if let u = URL(string: "https://github.com/sethTN/tunbridge-ios") { NSWorkspace.shared.open(u) }
                    }
                    .font(.subheadline)
                    .foregroundColor(WGTheme.aqua)
                }
                Spacer()
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text], allowsMultipleSelection: false) { res in
            if case .success(let urls) = res, let u = urls.first,
               let s = try? String(contentsOf: u, encoding: .utf8) {
                config = s
                TunnelManager.saveConfig(s)
            }
        }
        .sheet(isPresented: $showDetail) {
            TunnelDetailSheet(config: $config, editorDraft: $editorDraft, status: $status)
        }
        .onAppear {
            statusObserver = TunnelManager.observeStatus { st in
                vpnStatus = st
                if st == .disconnected || st == .invalid { status = "" }
            }
        }
        .onDisappear { if let o = statusObserver as? Timer { o.invalidate() } }
    }
}

// MARK: - Tunnel detail sheet (status + config editor + fail-over fallback)

struct TunnelDetailSheet: View {
    @Binding var config: String
    @Binding var editorDraft: String
    @Binding var status: String
    @State private var fallbackConfig = TunnelManager.loadFallbackConfig()
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("TunBridge").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.tint(WGTheme.aqua)
            }
            .padding()
            Form {
                Section("Config (WireGuard/AmneziaWG)") {
                    TextEditor(text: $config).frame(minHeight: 160)
                        .font(.system(.caption, design: .monospaced))
                    Button("Save") { TunnelManager.saveConfig(config) }.tint(WGTheme.aqua)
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
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 420)
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Fail-over tab (upstream "Auto-tunnel" tab): app-wide automation settings

struct FailoverTab: View {
    // Ben 2026-12-22: app-wide toggles, all ON by default, user-settable variables in UI
    @State private var ddnsRecovery = TunnelManager.loadDDNSRecoveryEnabled()
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @State private var maxSwitches = TunnelManager.intSetting("failoverMaxSwitches", 3)
    @State private var windowHours = TunnelManager.intSetting("failoverWindowHours", 6)
    @State private var holdDownMin = TunnelManager.intSetting("failoverHoldDownMinutes", 30)
    @State private var maxAttempts = TunnelManager.intSetting("failoverMaxAttempts", 2)
    @State private var staleSec = TunnelManager.intSetting("failoverStaleThresholdSec", 180)
    @State private var lastEvent = TunnelManager.lastFailoverEvent()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Fail-over").font(.largeTitle.bold()).padding(.horizontal, 24).padding(.vertical, 14)
                Form {
                    Section("Automation settings (on by default)") {
                        Toggle("DDNS recovery (re-resolve endpoints)", isOn: $ddnsRecovery)
                            .tint(WGTheme.aqua)
                            .onChange(of: ddnsRecovery) { _ in TunnelManager.setBoolSetting("ddnsRecoveryEnabled", ddnsRecovery) }
                        Toggle("Fail-over + fail-back", isOn: $failoverEnabled)
                            .tint(WGTheme.aqua)
                            .onChange(of: failoverEnabled) { _ in TunnelManager.saveFailover(TunnelManager.loadFallbackConfig(), enabled: failoverEnabled) }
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
                    Section {
                        Text("Last event: \(lastEvent)").font(.caption)
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: 560)
                .padding(.horizontal, 24)
            }
        }
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
    }
}

// MARK: - Settings tab

struct SettingsTab: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.largeTitle.bold()).padding(.horizontal, 24).padding(.vertical, 14)
            Form {
                Section("App") {
                    Text("TunBridge — family VPN (WireGuard/AmneziaWG) with DDNS recovery, fail-over and fail-back.")
                        .font(.caption)
                    if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                        Text("Version \(v)").font(.caption)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 560)
            .padding(.horizontal, 24)
        }
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
    }
}

// MARK: - Support tab

struct SupportTab: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Support").font(.largeTitle.bold()).padding(.horizontal, 24).padding(.vertical, 14)
            VStack(alignment: .leading, spacing: 10) {
                Button("Getting started guide") {
                    if let u = URL(string: "https://github.com/sethTN/tunbridge-ios") { NSWorkspace.shared.open(u) }
                }
                Button("Report an issue") {
                    if let u = URL(string: "https://github.com/sethTN/tunbridge-ios/issues") { NSWorkspace.shared.open(u) }
                }
            }
            .padding(.horizontal, 24)
            Spacer()
        }
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
    }
}
