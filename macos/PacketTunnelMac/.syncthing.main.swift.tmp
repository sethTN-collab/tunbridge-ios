import Foundation
import NetworkExtension

// R4: this process runs as root; redirect CFPreferences' home to the console user
// so app-group UserDefaults resolve to the real group container (see
// ConfigStore.sharedDefaults). Must happen before ANY CFPreferences/NE use.
if getuid() == 0 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/stat")
    p.arguments = ["-f", "%Su", "/dev/console"]
    let pipe = Pipe()
    p.standardOutput = pipe
    if (try? p.run()) != nil {
        p.waitUntilExit()
        if p.terminationStatus == 0,
           let data = try? pipe.fileHandleForReading.readToEnd(),
           let user = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !user.isEmpty, user != "root", user != "loginwindow" {
            setenv("HOME", "/Users/\(user)", 1)
        }
    }
}

autoreleasepool {
    NEProvider.startSystemExtensionMode()
}

dispatchMain()
