import ApplicationServices
import Foundation

// Launch a private synthetic fixture. Only query the child we created, never
// the system-wide focused application. Do not request any new permissions.
func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var obj: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, key as CFString, &obj) == .success else { return nil }
    return obj
}
func string(_ e: AXUIElement, _ key: String) -> String? { value(e, key) as? String }

func document(_ e: AXUIElement, _ depth: Int = 0) -> AXUIElement? {
    guard depth < 18, string(e, "AXRole") != "AXApplication" else { return nil }
    if string(e, "AXIdentifier") == "Leafglide.Document" { return e }
    if let children = value(e, "AXChildren") as? [AXUIElement] {
        for child in children { if let hit = document(child, depth + 1) { return hit } }
    }
    return nil
}

func check(_ e: AXUIElement) -> Bool {
    guard let n = value(e, "AXNumberOfCharacters") as? Int, n > 9 else { return false }
    var r = CFRange(location: n - 9, length: 9)
    guard let pos = AXValueCreate(.cfRange, &r) else { return false }
    var s: CFTypeRef?
    let a = AXUIElementCopyParameterizedAttributeValue(e, "AXStringForRange" as CFString, pos, &s)
    guard a == .success, s as? String == "GLIDE-END" else { return false }
    func selectionIs(_ expected: CFRange) -> Bool {
        guard let attr = value(e, "AXSelectedTextRange"), CFGetTypeID(attr) == AXValueGetTypeID() else {
            return false
        }
        var readback = CFRange()
        return AXValueGetValue(attr as! AXValue, .cfRange, &readback)
            && readback.location == expected.location && readback.length == expected.length
    }
    var writable: DarwinBoolean = true
    guard AXUIElementIsAttributeSettable(e, "AXValue" as CFString, &writable) == .success,
        !writable.boolValue,
        AXUIElementSetAttributeValue(e, "AXSelectedTextRange" as CFString, pos) == .success,
        selectionIs(r), string(e, "AXSelectedText") == "GLIDE-END"
    else { return false }
    var top = CFRange(location: 0, length: 0)
    guard let start = AXValueCreate(.cfRange, &top) else { return false }
    return AXUIElementSetAttributeValue(e, "AXSelectedTextRange" as CFString, start) == .success
        && selectionIs(top) && string(e, "AXSelectedText") == ""
}

func run(_ fixture: String) throws {
    guard ProcessInfo.processInfo.environment["LEAF_ALLOW_FOREGROUND"] == "1" else { exit(64) }
    guard AXIsProcessTrusted() else {
        print("Accessibility client access unavailable")
        exit(2)
    }
    let app = Process()
    let pipe = Pipe()
    app.executableURL = URL(fileURLWithPath: "dist/LeafglideBench.app/Contents/MacOS/Leafglide")
    app.environment = ProcessInfo.processInfo.environment.merging([
        "LEAF_INTERLEAVE": "ax-window", "LEAF_AX_CASE": fixture,
    ]) { $1 }
    app.standardInput = pipe
    try app.run()
    defer {
        try? pipe.fileHandleForWriting.close()
        app.waitUntilExit()
    }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 2)
    var role = "unavailable"
    var reached = false
    var selected = false
    var pageRotors = 0
    for _ in 0..<16 {
        Thread.sleep(forTimeInterval: 0.15)
        guard app.isRunning else { break }
        guard let list = value(ax, "AXWindows") as? [AXUIElement], let w = list.first else { continue }
        role = string(w, "AXRole") ?? "unknown"
        if let text = document(w) {
            reached = true
            selected = check(text)
            if selected {
                if let parent = value(text, "AXParent"), CFGetTypeID(parent) == AXUIElementGetTypeID() {
                    let page = parent as! AXUIElement
                    if string(page, "AXRole") == "AXGroup" {
                        pageRotors = (value(page, "AXCustomRotors") as? [Any])?.count ?? 0
                    }
                }
                break
            }
        }
    }
    let result: [String: Any] = [
        "windowRole": role, "reached": reached, "verified": selected, "pageRotors": pageRotors,
    ]
    print("CLIENT_RESULT", String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
    try pipe.fileHandleForWriting.write(contentsOf: Data("inspect\nsource\nsource\nnext\n".utf8))
}
try run(CommandLine.arguments[1])
