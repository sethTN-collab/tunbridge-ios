import SwiftUI
import NetworkExtension
import ServiceManagement

// Layout matched to upstream WG Tunnel desktop screenshots (2026-12-24) + source
// (wgtunnel-desktop composeApp): 88-wide nav rail (hamburger, Tunnels/Auto-tunnel/
// Settings/Support), flat tunnel rows (status dot, name, chevron, switch w/ divider),
// pushed detail view (back arrow + name title, aqua section headers, icon rows),
// Auto-tunnel tab = status banner + pill Start button + grouped network rows,
// Settings/Support = grouped icon rows. Palette: ui/theme/Colors.kt.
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
        case .failover: return "Auto-tunnel"   // upstream tab name; holds our fail-over automation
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

// One shared status observer for the whole app (2026-12-24: per-tab observers each blocked the
// main thread via loadAllFromPreferences — the tab-switch lag Ben reported).
final class VPNStatusModel: ObservableObject {
    static let shared = VPNStatusModel()
    @Published var status: NEVPNStatus = .invalid
    @Published var lastEvent: String = TunnelManager.lastFailoverEvent()
    @Published var lastStartError: String = TunnelManager.lastStartError()
    private var observer: Any?
    private init() {
        observer = TunnelManager.observeStatus { st in
            DispatchQueue.main.async {
                self.status = st
                self.lastEvent = TunnelManager.lastFailoverEvent()
                self.lastStartError = TunnelManager.lastStartError()
            }
        }
    }
}

struct ContentView: View {
    @State private var tab: Tab = .tunnels
    @ObservedObject private var vpn = VPNStatusModel.shared

    var body: some View {
        HStack(spacing: 0) {
            // Nav rail (upstream WideNavigationRail, 88dp, App.kt)
            VStack(spacing: 18) {
                Image(systemName: "line.3.horizontal")
                    .foregroundColor(WGTheme.coolGray)
                    .padding(.top, 16)
                ForEach(Tab.allCases) { t in
                    VStack(spacing: 3) {
                        Image(systemName: t.icon)
                            .font(.title2)
                            .foregroundColor(tab == t ? WGTheme.aqua : WGTheme.coolGray)
                            .frame(width: 38, height: 30)
                            .background(tab == t ? WGTheme.aqua.opacity(0.18) : Color.clear)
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

            Group {
                switch tab {
                case .tunnels: TunnelsTab()
                case .failover: FailoverTab()
                case .settings: SettingsTab()
                case .support: SupportTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Shared bits

private struct SectionHeader: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.bold())
            .foregroundColor(WGTheme.aqua)
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }
}

private struct RowDivider: View {
    var body: some View { Divider().padding(.leading, 56) }
}

// Flat list row: icon, title, subtitle, trailing (chevron and/or switch) — upstream ListItem style
private struct IconRow<Trailing: View>: View {
    let icon: String
    let title: String
    let subtitle: String?
    let enabled: Bool
    @ViewBuilder let trailing: () -> Trailing
    init(icon: String, title: String, subtitle: String? = nil, enabled: Bool = true, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.icon = icon; self.title = title; self.subtitle = subtitle; self.enabled = enabled; self.trailing = trailing
    }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(enabled ? WGTheme.offWhite : WGTheme.coolGray)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(enabled ? WGTheme.offWhite : WGTheme.coolGray)
                if let s = subtitle {
                    Text(s).font(.caption).foregroundColor(WGTheme.coolGray)
                }
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }
}

// MARK: - Tunnels tab

struct TunnelsTab: View {
    @State private var config = TunnelManager.loadConfig() ?? ""
    @State private var status = "Idle"
    @State private var tunnelName = TunnelManager.tunnelName()
    @ObservedObject private var vpn = VPNStatusModel.shared
    @State private var showImporter = false
    @State private var showEditor = false
    @State private var navPath: [String] = []

    private var isConnected: Bool { vpn.status == .connected }
    private var statusText: String {
        if !status.isEmpty && status != "Connected" && status != "Idle" { return status }
        switch vpn.status {
        case .connected: return "Connected"
        case .connecting, .reasserting: return "Connecting…"
        case .disconnected:
            // 2026-12-24: after a failed start, show the sysex's mirrored error instead of "Idle"
            let e = vpn.lastStartError
            return e.isEmpty ? "Disconnected" : "Error: \(e)"
        default: return "Idle"
        }
    }
    private var hasConfig: Bool { !config.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                // Top bar (upstream TopAppBar: title left, "+" right)
                HStack {
                    Text("Tunnels").font(.largeTitle.bold())
                    Spacer()
                    Menu {
                        Button("Import from file") { showImporter = true }
                        Button("Import from clipboard") {
                            if let s = NSPasteboard.general.string(forType: .string) { config = s; TunnelManager.saveConfig(s) }
                        }
                        Button("Create from scratch") { showEditor = true }
                    } label: {
                        Image(systemName: "plus").font(.title2).foregroundColor(WGTheme.aqua)
                    }
                    .menuStyle(.borderlessButton)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)

                if hasConfig {
                    ScrollView {
                        VStack(spacing: 0) {
                            // Flat tunnel row (upstream TunnelList item: dot, name, chevron, switch+divider).
                            // 2026-12-24: Toggle must live OUTSIDE the row Button — nested in a Button its
                            // taps were swallowed and "start" did nothing (Ben-reported).
                            HStack(spacing: 12) {
                                Button { navPath.append("detail") } label: {
                                    HStack(spacing: 12) {
                                        Circle()
                                            .fill(isConnected ? WGTheme.healthy : WGTheme.coolGray)
                                            .frame(width: 10, height: 10)
                                        Text(tunnelName).foregroundColor(WGTheme.offWhite)
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundColor(WGTheme.coolGray).font(.caption)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider().frame(height: 20)
                                Toggle("", isOn: Binding(
                                    get: { isConnected },
                                    set: { on in
                                        if on { TunnelManager.start { err in if let err { status = "Error: \(err.localizedDescription)" } } }
                                        else { TunnelManager.stop() }
                                    }))
                                .labelsHidden().tint(WGTheme.aqua)
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            RowDivider()
                        }
                    }
                } else {
                    Spacer()
                    VStack(spacing: 14) {
                        Circle()
                            .fill(WGTheme.shark)
                            .frame(width: 88, height: 88)
                            .overlay(Image(systemName: "lock.shield").font(.largeTitle).foregroundColor(WGTheme.aqua))
                        Text("No tunnels yet").font(.title2.bold())
                        Text("TunBridge doesn't provide VPN servers. Add a WireGuard config from your VPN provider or your own server.")
                            .font(.subheadline).foregroundColor(WGTheme.coolGray)
                            .multilineTextAlignment(.center).frame(maxWidth: 340)
                        Menu {
                            Button("Import from file") { showImporter = true }
                            Button("Import from clipboard") {
                                if let s = NSPasteboard.general.string(forType: .string) { config = s; TunnelManager.saveConfig(s) }
                            }
                            Button("Create from scratch") { showEditor = true }
                        } label: {
                            Label("Add a tunnel", systemImage: "plus")
                                .font(.headline).foregroundColor(WGTheme.balticSea)
                                .padding(.horizontal, 24).padding(.vertical, 12)
                                .background(WGTheme.aqua).clipShape(Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        Button("Getting started guide") {
                            if let u = URL(string: "https://github.com/sethTN/tunbridge-ios") { NSWorkspace.shared.open(u) }
                        }
                        .font(.subheadline).foregroundColor(WGTheme.aqua)
                    }
                    Spacer()
                }
            }
            .navigationDestination(for: String.self) { _ in
                TunnelDetailView(config: $config, showEditor: $showEditor, tunnelName: $tunnelName)
            }
            .background(WGTheme.balticSea)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text], allowsMultipleSelection: false) { res in
            if case .success(let urls) = res, let u = urls.first,
               let s = try? String(contentsOf: u, encoding: .utf8) {
                config = s; TunnelManager.saveConfig(s)
                // upstream wg-tunnel names the tunnel from the .conf filename
                tunnelName = u.deletingPathExtension().lastPathComponent
                TunnelManager.setTunnelName(tunnelName)
            }
        }
        .sheet(isPresented: $showEditor) { ConfigEditorSheet(config: $config) }
    }
}

// MARK: - Tunnel detail (pushed; upstream detail screen: back arrow + name, aqua section headers)

struct TunnelDetailView: View {
    @Binding var config: String
    @Binding var showEditor: Bool
    @Binding var tunnelName: String
    @Environment(\.dismiss) private var dismiss
    @State private var showRename = false
    @State private var fallbackConfig = TunnelManager.loadFallbackConfig()
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @State private var ddnsRecovery = TunnelManager.loadDDNSRecoveryEnabled()
    @State private var maxSwitches = TunnelManager.intSetting("failoverMaxSwitches", 3)
    @State private var windowHours = TunnelManager.intSetting("failoverWindowHours", 6)
    @State private var holdDownMin = TunnelManager.intSetting("failoverHoldDownMinutes", 30)
    @State private var maxAttempts = TunnelManager.intSetting("failoverMaxAttempts", 2)
    @State private var staleSec = TunnelManager.intSetting("failoverStaleThresholdSec", 180)
    @State private var lastEvent = TunnelManager.lastFailoverEvent()
    @State private var showFallbackEditor = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                SectionHeader(text: "Configuration")
                Button { showRename = true } label: {
                    IconRow(icon: "pencil", title: "Name", subtitle: tunnelName) {
                        Image(systemName: "chevron.right").foregroundColor(WGTheme.coolGray).font(.caption)
                    }
                }
                .buttonStyle(.plain)
                RowDivider()
                Button { showEditor = true } label: {
                    IconRow(icon: "doc.text", title: "Edit configuration") {
                        Image(systemName: "chevron.right").foregroundColor(WGTheme.coolGray).font(.caption)
                    }
                }
                .buttonStyle(.plain)
                RowDivider()

                SectionHeader(text: "Fail-over")
                IconRow(icon: "arrow.triangle.2.circlepath", title: "Enable fail-over to fallback",
                        subtitle: "Fail-back returns to the primary automatically after a hold-down.") {
                    Toggle("", isOn: $failoverEnabled).labelsHidden().tint(WGTheme.aqua)
                        .onChange(of: failoverEnabled) { _ in TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }
                }
                RowDivider()
                Button { showFallbackEditor = true } label: {
                    IconRow(icon: "network", title: "Fallback configuration", subtitle: fallbackConfig.isEmpty ? "None" : "Configured") {
                        Image(systemName: "chevron.right").foregroundColor(WGTheme.coolGray).font(.caption)
                    }
                }
                .buttonStyle(.plain)
                RowDivider()

                SectionHeader(text: "Automation")
                IconRow(icon: "arrow.clockwise", title: "Dynamic DNS auto-update",
                        subtitle: "Re-resolve endpoint hostnames when their IP changes") {
                    Toggle("", isOn: $ddnsRecovery).labelsHidden().tint(WGTheme.aqua)
                        .onChange(of: ddnsRecovery) { _ in TunnelManager.setBoolSetting("ddnsRecoveryEnabled", ddnsRecovery) }
                }
                RowDivider()
                StepperRow(title: "Max fail-overs per window", value: $maxSwitches, range: 1...10, unit: "")
                    .onChange(of: maxSwitches) { _ in TunnelManager.setIntSetting("failoverMaxSwitches", maxSwitches) }
                RowDivider()
                StepperRow(title: "Budget window", value: $windowHours, range: 1...24, unit: "h")
                    .onChange(of: windowHours) { _ in TunnelManager.setIntSetting("failoverWindowHours", windowHours) }
                RowDivider()
                StepperRow(title: "Fail-back delay", value: $holdDownMin, range: 5...120, unit: "min")
                    .onChange(of: holdDownMin) { _ in TunnelManager.setIntSetting("failoverHoldDownMinutes", holdDownMin) }
                RowDivider()
                StepperRow(title: "Max fail-back attempts", value: $maxAttempts, range: 1...5, unit: "")
                    .onChange(of: maxAttempts) { _ in TunnelManager.setIntSetting("failoverMaxAttempts", maxAttempts) }
                RowDivider()
                StepperRow(title: "Unhealthy after", value: $staleSec, range: 60...600, unit: "s")
                    .onChange(of: staleSec) { _ in TunnelManager.setIntSetting("failoverStaleThresholdSec", staleSec) }
                RowDivider()
                Text("Last event: \(lastEvent)").font(.caption).foregroundColor(WGTheme.coolGray)
                    .padding(.horizontal, 24).padding(.vertical, 8)
            }
        }
        .navigationTitle(tunnelName)
        .sheet(isPresented: $showEditor) { ConfigEditorSheet(config: $config) }
        .sheet(isPresented: $showFallbackEditor) { ConfigEditorSheet(config: $fallbackConfig, onSave: { TunnelManager.saveFailover(fallbackConfig, enabled: failoverEnabled) }) }
        .sheet(isPresented: $showRename) {
            RenameSheet(name: $tunnelName)
        }
        .background(WGTheme.balticSea)
    }
}

private struct RenameSheet: View {
    @Binding var name: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            Text("Rename tunnel").font(.headline)
            TextField("Tunnel name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
            HStack {
                Button("Cancel") { dismiss() }
                Button("Save") {
                    TunnelManager.setTunnelName(name)
                    dismiss()
                }
                .tint(WGTheme.aqua)
            }
        }
        .padding()
        .frame(width: 320)
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
        .preferredColorScheme(.dark)
    }
}

private struct StepperRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String
    var body: some View {
        HStack(spacing: 14) {
            Text(title).foregroundColor(WGTheme.offWhite)
            Spacer()
            Text("\(value)\(unit.isEmpty ? "" : " \(unit)")").foregroundColor(WGTheme.coolGray)
            Stepper("", value: $value, in: range).labelsHidden()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }
}

struct ConfigEditorSheet: View {
    @Binding var config: String
    var onSave: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Configuration").font(.title2.bold())
                Spacer()
                Button("Save") { TunnelManager.saveConfig(config); onSave?(); dismiss() }.tint(WGTheme.aqua)
                Button("Cancel") { dismiss() }
            }
            .padding()
            TextEditor(text: $config)
                .font(.system(.caption, design: .monospaced))
                .padding(.horizontal)
        }
        .frame(minWidth: 520, minHeight: 380)
        .background(WGTheme.balticSea)
        .foregroundColor(WGTheme.offWhite)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Fail-over tab (upstream "Auto-tunnel": banner + pill button + grouped rows)

struct FailoverTab: View {
    @State private var failoverEnabled = TunnelManager.loadFailoverEnabled()
    @State private var ddnsRecovery = TunnelManager.loadDDNSRecoveryEnabled()
    @ObservedObject private var vpn = VPNStatusModel.shared
    private var lastEvent: String { vpn.lastEvent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Auto-tunnel").font(.largeTitle.bold()).padding(.horizontal, 24).padding(.vertical, 14)

                // Banner (upstream: "Auto-tunnel is not running" + Start pill)
                HStack(spacing: 12) {
                    Image(systemName: "info.circle").foregroundColor(WGTheme.aqua)
                    Text(failoverEnabled ? "Fail-over automation is on" : "Fail-over automation is off")
                        .foregroundColor(WGTheme.offWhite)
                    Spacer()
                    Button(failoverEnabled ? "Stop" : "Start") {
                        failoverEnabled.toggle()
                        TunnelManager.saveFailover(TunnelManager.loadFallbackConfig(), enabled: failoverEnabled)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WGTheme.aqua)
                    .foregroundColor(WGTheme.balticSea)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(WGTheme.shark)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 24)

                SectionHeader(text: "Automation")
                IconRow(icon: "arrow.clockwise", title: "Dynamic DNS auto-update",
                        subtitle: "Re-resolve endpoint hostnames when their IP changes") {
                    Toggle("", isOn: $ddnsRecovery).labelsHidden().tint(WGTheme.aqua)
                        .onChange(of: ddnsRecovery) { _ in TunnelManager.setBoolSetting("ddnsRecoveryEnabled", ddnsRecovery) }
                }
                RowDivider()
                IconRow(icon: "bolt", title: "Fail-over + fail-back",
                        subtitle: "Switch to the fallback config when the primary is unhealthy") {
                    Toggle("", isOn: $failoverEnabled).labelsHidden().tint(WGTheme.aqua)
                        .onChange(of: failoverEnabled) { _ in TunnelManager.saveFailover(TunnelManager.loadFallbackConfig(), enabled: failoverEnabled) }
                }
                RowDivider()
                Text("Last event: \(lastEvent)").font(.caption).foregroundColor(WGTheme.coolGray)
                    .padding(.horizontal, 24).padding(.vertical, 8)
            }
        }
        .background(WGTheme.balticSea)
    }
}

// MARK: - Settings tab (upstream Settings: grouped icon rows)

struct SettingsTab: View {
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var darkAppearance = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings").font(.largeTitle.bold()).padding(.horizontal, 24).padding(.vertical, 14)

                SectionHeader(text: "General")
                IconRow(icon: "circle.lefthalf.filled", title: "Appearance", subtitle: darkAppearance ? "Dark" : "Light") {
                    Image(systemName: "chevron.down").foregroundColor(WGTheme.coolGray).font(.caption)
                }
                RowDivider()
                IconRow(icon: "list.bullet.rectangle", title: "Local logs monitor", subtitle: "Provider log storage with live viewer") {
                    Image(systemName: "chevron.right").foregroundColor(WGTheme.coolGray).font(.caption)
                }
                RowDivider()
                IconRow(icon: "power", title: "At Login", subtitle: "Launch TunBridge automatically when you log in") {
                    Toggle("", isOn: $launchAtLogin).labelsHidden().tint(WGTheme.aqua)
                        .onChange(of: launchAtLogin) { on in
                            do {
                                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            } catch {
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
                RowDivider()

                SectionHeader(text: "About")
                IconRow(icon: "gearshape", title: "App version",
                        subtitle: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—", enabled: false) {
                    EmptyView()
                }
                RowDivider()
            }
        }
        .background(WGTheme.balticSea)
    }
}

// MARK: - Support tab (upstream Support: Resources / Contact / About link rows)

struct SupportTab: View {
    private func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Support").font(.largeTitle.bold()).padding(.horizontal, 24).padding(.vertical, 14)
                Text("Thank you for using TunBridge!").font(.headline).padding(.horizontal, 24)

                SectionHeader(text: "Resources")
                LinkRow(icon: "book", title: "Read the docs", action: { open("https://github.com/sethTN/tunbridge-ios") })
                RowDivider()
                LinkRow(icon: "globe", title: "App website", action: { open("https://github.com/sethTN/tunbridge-ios") })
                RowDivider()
                LinkRow(icon: "ladybug", title: "Open an issue", action: { open("https://github.com/sethTN/tunbridge-ios/issues") })
                RowDivider()

                SectionHeader(text: "About")
                IconRow(icon: "gearshape", title: "App version",
                        subtitle: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—", enabled: false) {
                    EmptyView()
                }
                RowDivider()
            }
        }
        .background(WGTheme.balticSea)
    }
}

private struct LinkRow: View {
    let icon: String
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            IconRow(icon: icon, title: title) {
                Image(systemName: "arrow.up.right.square").foregroundColor(WGTheme.coolGray).font(.caption)
            }
        }
        .buttonStyle(.plain)
    }
}
