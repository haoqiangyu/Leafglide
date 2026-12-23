#if LEAF_BENCH || LEAF_OUTLINE_PROBE
    import AppKit
    import SwiftUI
    import ReaderCore
    import ReaderRendering

    final class NavigationRow: NSView { var active = false }

#endif

#if LEAF_BENCH
    struct NavigationBenchmark {
        let desk: Desk
        let name: String
        let rounds: Int

        @MainActor func run() async throws {
            guard let doc = desk.doc, doc.headings.count >= 24,
                let window = desk.window, desk.sidebar, !desk.files
            else { exit(2) }
            let reader = desk.reader
            let last = doc.headings.count - 1
            var rows = [[String: Any]]()
            func command(_ id: String) {
                let item = NSMenuItem()
                item.representedObject = id
                app.run(item)
            }
            func present() {
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
            }
            func check(_ operation: String, _ index: Int, parent: Int? = nil, _ body: () -> Void) async throws {
                let heading = doc.headings[index]
                let start = CACurrentMediaTime()
                body()
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.async { c.resume() }
                }
                present()
                let ms = (CACurrentMediaTime() - start) * 1000
                let block = doc.blocks[heading.block]
                let position = desk.source ? doc.source.utf16(block.source.lowerBound) : block.range.location
                let visible = reader.pointVisible(position)
                let selected = desk.section == heading.id
                let expected = doc.headings[parent ?? index].id
                func markerRect() -> NSRect? {
                    for view in desk.outlineMarkers.allObjects
                    where view.window === window && !view.isHiddenOrHasHiddenAncestor {
                        guard view.identifier?.rawValue == expected, view.active else { continue }
                        let rect = view.convert(view.bounds, to: nil)
                        let offset = desk.library.language.rightToLeft ? window.frame.width - rect.midX : rect.midX
                        if rect.height > 0 && offset < desk.sidebarWidth && rect.midY >= 36
                            && rect.midY < window.frame.height - 89
                        {
                            return rect
                        }
                    }
                    return nil
                }
                for _ in 0..<40 {
                    if markerRect() != nil { break }
                    try await Task.sleep(nanoseconds: 4_000_000)
                    present()
                }
                let ready = (CACurrentMediaTime() - start) * 1000
                try await Task.sleep(nanoseconds: 30_000_000)
                present()
                let rect = markerRect()
                let active = desk.outlineMarkers.allObjects.filter { $0.window === window && $0.active }.count
                let outlined = rect != nil && desk.outlineSelection == expected && active == 1
                let anchor = reader.visibleAnchor
                rows.append([
                    "op": operation, "heading": index, "ms": ms, "source": desk.source,
                    "visible": visible, "selected": selected, "outlined": outlined,
                    "rowY": rect?.midY ?? 0, "readyMs": ready, "active": active,
                    "stable": reader.pointVisible(position) && desk.section == heading.id,
                    "anchor": doc.restore(anchor) == block.range.location,
                    "history": desk.active.back.count, "forward": desk.active.forward.count,
                    "textKit2": reader.usesTextKit2, "progress": desk.progress,
                ])
            }
            func visit(_ index: Int) {
                desk.visit(doc.headings[index])
            }
            for _ in 0..<rounds {
                try await check("end", last) { visit(last) }
                try await check("start", 0) { visit(0) }
            }
            let mid = last / 2
            try await check("middle", mid) { visit(mid) }
            try await check("next", mid + 1) { command("down") }
            try await check("previous", mid) { command("up") }
            try await check("rapid", mid + 3) {
                for _ in 0..<3 { command("down") }
            }
            try await check("tail", last - 1) { visit(last - 1) }
            try await check("tailNext", last) { command("down") }
            try await check("source", last) { command("source") }
            try await check("rawPrevious", last - 1) { command("up") }
            try await check("body", last - 1) { command("source") }
            try await check("link", mid) { desk.navigate(doc.headings[mid].id) }
            let order = (0...10).map { $0.isMultiple(of: 2) ? last - $0 : $0 + 3 }
            for i in order { try await check("visit", i) { visit(i) } }
            for i in order.dropLast().reversed() { try await check("back", i) { command("back") } }
            for i in order.dropFirst() { try await check("forward", i) { command("forward") } }
            let parent = doc.headings.first!.level < doc.headings[1].level
            if parent {
                try await check("collapse", order.last!, parent: 0) {
                    desk.active.folded.insert(doc.headings[0].id)
                    desk.refreshOutline()
                }
                try await check("nestedNext", order.last! + 1, parent: 0) { command("down") }
                try await check("expand", order.last! + 1) {
                    desk.active.folded.removeAll()
                    desk.refreshOutline()
                }
            }
            let expected = order.last! + (parent ? 1 : 0)
            desk.files = true
            try await Task.sleep(nanoseconds: 40_000_000)
            present()
            try await check("outline", expected) { desk.files = false }
            command("side")
            try await Task.sleep(nanoseconds: 40_000_000)
            present()
            try await check("sidebar", expected) { command("side") }
            let result: [String: Any] = [
                "name": name, "headings": doc.headings.count, "rows": rows, "peakMiB": Bench.memory(peak: true),
            ]
            print("NAV " + String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
