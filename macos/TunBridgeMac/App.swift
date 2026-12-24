import SwiftUI
import NetworkExtension
import Security

@main
struct TunBridgeMacApp: App {
    init() {
        // R4 (review): test hooks must NEVER ship in a release binary — any local process could
        // otherwise relaunch us with --args to overwrite the keychain VPN config and auto-connect.
        // Gated to DEBUG builds AND to a live get-task-allow entitlement at runtime.
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        var debugOK = false
        if let task = SecTaskCreateFromSelf(nil),
           let v = SecTaskCopyValueForEntitlement(task, "com.apple.security.get-task-allow" as CFString, nil) {
            debugOK = (v as? Bool) == true
        }
        if debugOK {
            if let i = a.firstIndex(of: "--seedconfig"), i + 1 < a.count {
                if let txt = try? String(contentsOfFile: a[i + 1], encoding: .utf8) {
                    TunnelManager.saveConfig(txt)
                }
            }
            if a.contains("--autoconnect") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    TunnelManager.start { _ in }
                }
            }
        }
        #endif
    }
    var body: some Scene {
        MenuBarExtra("TunBridge", systemImage: "lock.shield") {
            MenuBarView()
        }
        // Match upstream wg-tunnel desktop: a real window visible on launch
        // (upstream Main.kt: MaterialDecoratedWindow(visible=true), min 640x480),
        // app keeps running when the window is closed (upstream onCloseRequest = hide).
        WindowGroup(id: "main", title: "TunBridge") {
            ContentView()
        }
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 640, height: 480)
        .windowResizability(.contentSize)
    }
}

struct MenuBarView: View {
    @Environment(\.openWindow) private var openWindow
    @State private var status = "Idle"
    @State private var vpnStatus: NEVPNStatus = .invalid
    @State private var statusObserver: Any?
    @State private var lastEvent = TunnelManager.lastFailoverEvent()
    private var statusText: String {
        if !status.isEmpty && status != "Idle" && status != "Connected" { return status }
        return vpnStatus == .connected ? "Connected" : (vpnStatus == .connecting || vpnStatus == .reasserting ? "Connecting…" : "Idle")
    }

    var body: some View {
        VStack {
        Text("TunBridge: \(statusText)")
        Text("Last event: \(lastEvent)").font(.caption)
        Divider()
        Button("Show TunBridge") { openWindow(id: "main") }
        Button("Connect") {
            TunnelManager.start { err in
                if let err { status = "Error: \(err.localizedDescription)" }
            }
        }
        Button("Disconnect") {
            TunnelManager.stop()
        }
        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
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
