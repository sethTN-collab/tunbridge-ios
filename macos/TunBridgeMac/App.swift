import SwiftUI

@main
struct TunBridgeMacApp: App {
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
