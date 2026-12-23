import SwiftUI

@main
struct TunBridgeMacApp: App {
    init() {
        // test hook (inert unless launched with --seedconfig/--autoconnect): seed keychain config and auto-start
        let a = ProcessInfo.processInfo.arguments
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
    var body: some Scene {
        MenuBarExtra("TunBridge", systemImage: "lock.shield") {
            MenuBarView()
        }
        WindowGroup("TunBridge") {
            ContentView()
        }
    }
}

struct MenuBarView: View {
    @State private var status = "Idle"
    @State private var lastEvent = TunnelManager.lastFailoverEvent()

    var body: some View {
        Text("TunBridge: \(status)")
        Text("Last event: \(lastEvent)").font(.caption)
        Divider()
        Button("Connect") {
            TunnelManager.start { err in
                status = err == nil ? "Connected" : "Error: \(err!.localizedDescription)"
            }
        }
        Button("Disconnect") {
            TunnelManager.stop()
            status = "Idle"
        }
        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
    }
}
