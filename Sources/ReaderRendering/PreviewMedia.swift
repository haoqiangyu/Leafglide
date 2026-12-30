import AppKit
import ReaderCore

/// Only the Finder preview's background preparation lane waits. The main
/// thread runs the same offline, restricted renderers as the reading window.
package final class PreviewMedia {
    private let deadline = DispatchTime.now() + .seconds(3)
    private var graphs = 6, formulas = 96
    private let dark: Bool
    package init(dark: Bool) { self.dark = dark }

    private final class Request {
        let done = DispatchSemaphore(value: 0)
        var image: NSImage?
        var subscription: Resources.Subscription?
        func finish(_ bitmap: Bitmap?) {
            image = bitmap?.image
            done.signal()
        }
    }

    package func render(_ code: String, document: Snapshot, diagram: Bool, display: Bool,
                        width: CGFloat, op: BlockOperation) -> NSImage? {
        guard !Thread.isMainThread, !op.isCancelled, DispatchTime.now() < deadline else { return nil }
        if diagram {
            guard graphs > 0 else { return nil }
            graphs -= 1
        } else {
            guard formulas > 0 else { return nil }
            formulas -= 1
        }
        let request = Request()
        DispatchQueue.main.async { [deadline, dark] in
            guard !op.isCancelled, DispatchTime.now() < deadline else { request.finish(nil); return }
            var style = ReadingStyle()
            style.dark = dark
            style.size = 15
            if diagram {
                request.subscription = Resources.shared.request(code, document: document, style: style,
                    width: min(1000, width), diagram: true, completion: request.finish)
            } else {
                request.finish(Resources.shared.formula(code, style, display))
            }
        }
        while !op.isCancelled, DispatchTime.now() < deadline {
            if request.done.wait(timeout: .now() + .milliseconds(25)) == .success {
                return request.image
            }
        }
        DispatchQueue.main.async { request.subscription?.cancel() }
        return nil
    }
}
