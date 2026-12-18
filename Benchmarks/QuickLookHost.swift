import AppKit
import QuickLookUI

guard ProcessInfo.processInfo.environment["LEAF_ALLOW_FOREGROUND"] == "1" else { exit(64) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let window = NSWindow(
    contentRect: NSRect(x: 60, y: 60, width: 760, height: 660),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
window.isReleasedWhenClosed = false
window.title = "Leafglide · Quick Look"
let content = QLPreviewView(frame: window.contentView!.bounds, style: .normal)!
content.shouldCloseWithWindow = false
window.contentView = content
window.orderBack(nil)
// Use a fresh URL for each item to avoid returning a cached preview.
for argument in CommandLine.arguments.dropFirst() {
    let parts = argument.split(separator: ":", maxSplits: 1)
    let path = String(parts[1])
    let delay = Double(parts[0])!
    let url = URL(fileURLWithPath: path)
    content.previewItem = url as NSURL
    print("request", Date().timeIntervalSince1970)
    fflush(stdout)
    RunLoop.main.run(until: Date().addingTimeInterval(delay))
}
content.close()
window.close()
RunLoop.main.run(until: Date().addingTimeInterval(0.3))
