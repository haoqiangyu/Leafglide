// Drives only a newly spawned InterfaceProbe and its own temporary Markdown files.
// Requires an unlocked desktop and pre-existing AX permission. No system events.
import AppKit
import ApplicationServices

func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else { return nil }
    return result
}

guard ProcessInfo.processInfo.environment["LEAF_ALLOW_FOREGROUND"] == "1",
    CommandLine.arguments.count == 4, ["one", "two"].contains(CommandLine.arguments[3]),
    AXIsProcessTrusted() else { exit(64) }
let multi = CommandLine.arguments[3] == "two"
let names = multi ? ["Leafglide 设计周报", "Leafglide 验收记录"] : ["Leafglide 设计周报"]
let child = Process()
child.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
child.arguments = [CommandLine.arguments[2]]
var env = ProcessInfo.processInfo.environment
env["LEAF_PICKER_AX"] = "1"
env["LEAF_PICKER_MULTI"] = multi ? "1" : "0"
child.environment = env
try child.run()
let target = AXUIElementCreateApplication(child.processIdentifier)
AXUIElementSetMessagingTimeout(target, 0.35)
var selected = false
var pressed = false

func children(_ item: AXUIElement) -> [AXUIElement] {
    attribute(item, "AXChildren") as? [AXUIElement] ?? []
}

func label(_ item: AXUIElement, depth: Int = 0) -> String? {
    guard depth < 5 else { return nil }
    for key in ["AXValue", "AXTitle", "AXDescription", "AXFilename"] {
        if let value = attribute(item, key) as? String,
            let match = names.first(where: { value == $0 || value == $0 + ".md" || value == $0 + ".MD" }) {
            return match
        }
    }
    for element in children(item) {
        if let match = label(element, depth: depth + 1) { return match }
    }
    return nil
}

func visit(_ item: AXUIElement, depth: Int = 0, sheet: Bool = false) {
    guard !pressed, child.isRunning, depth < 16 else { return }
    let role = attribute(item, "AXRole") as? String
    if sheet, role == "AXOutline" || role == "AXTable" {
        guard !selected else { return }
        // Section headers may also be AXRows. Only select exact fixture names.
        var matches = [String: AXUIElement]()
        for row in children(item) where attribute(row, "AXRole") as? String == "AXRow" {
            guard let name = label(row) else { continue }
            guard matches.updateValue(row, forKey: name) == nil else { return }
        }
        let rows = names.compactMap { matches[$0] }
        guard rows.count == names.count else { return }
        let status = AXUIElementSetAttributeValue(item, "AXSelectedRows" as CFString, rows as CFArray)
        selected = status == .success
        print("AX_SELECTION", rows.count, status.rawValue)
        return
    }
    if selected, sheet, role == "AXButton",
        let name = attribute(item, "AXTitle") as? String, ["打开", "Open", "打開"].contains(name),
        attribute(item, "AXEnabled") as? Bool == true {
        let result = AXUIElementPerformAction(item, "AXPress" as CFString)
        pressed = true
        print("AX_OPEN", result.rawValue)
        return
    }
    for element in children(item).prefix(80) {
        visit(element, depth: depth + 1, sheet: sheet || role == "AXSheet")
    }
}

while child.isRunning {
    if !pressed, let windows = attribute(target, "AXWindows") as? [AXUIElement] {
        for window in windows { visit(window) }
    }
    Thread.sleep(forTimeInterval: 0.12)
}
child.waitUntilExit()
guard child.terminationStatus == 0 else { exit(child.terminationStatus) }
guard selected && pressed else { exit(66) }
