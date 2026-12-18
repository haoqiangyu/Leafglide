import AppKit
import ApplicationServices

// Inspect only our own test child. No global events or permission prompts.
func value(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else { return nil }
    return result
}
var observations = Set<String>()
func visit(_ item: AXUIElement, depth: Int = 0) {
    guard depth < 12 else { return }
    for name in ["AXDescription", "AXTitle", "AXHelp"] {
        if let title = value(item, name) as? String, ["更多操作", "More actions"].contains(title),
           let role = value(item, "AXRole") as? String, let enabled = value(item, "AXEnabled") as? Bool {
            let state = "\(title) \(role) \(enabled)"
            if observations.insert(state).inserted { print("AX_MENU", state); fflush(stdout) }
            return
        }
    }
    if let children = value(item, "AXChildren") as? [AXUIElement] {
        for child in children { visit(child, depth: depth + 1) }
    }
}
guard CommandLine.arguments.count == 2, AXIsProcessTrusted() else { exit(64) }
let child = Process()
child.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
child.environment = ProcessInfo.processInfo.environment.merging(["LEAF_MENU_AX": "1"]) { $1 }
try child.run()
let target = AXUIElementCreateApplication(child.processIdentifier)
AXUIElementSetMessagingTimeout(target, 0.2)
while child.isRunning {
    for window in value(target, "AXWindows") as? [AXUIElement] ?? [] {
        visit(window)
    }
    Thread.sleep(forTimeInterval: 0.1)
}
child.waitUntilExit()
guard child.terminationStatus == 0 else { exit(child.terminationStatus) }
for name in ["更多操作", "More actions"] {
    for enabled in [true, false] {
        guard observations.contains("\(name) AXMenuButton \(enabled)") else { exit(68) }
    }
}
