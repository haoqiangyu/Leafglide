#if LEAF_BENCH
    import AppKit
    import ReaderCore

    extension ReadingView {
        // Include AppKit drawing here. The holdDrag event probe times only
        // dispatch inside drag(at:) and independently observes timer cadence.
        public func sweep() -> [String: Any] {
            guard let window, let doc else { return [:] }
            let hits = Search.matches(in: doc.body, query: "0")
            search(hits, index: hits.isEmpty ? -1 : 0, jump: false)
            jump(to: 0, flash: false)
            window.displayIfNeeded()
            CATransaction.flush()
            interacting = true
            changedSelection()
            var samples = [[Double]]()
            let top = viewport.minY
            var longest = NSRange()
            for i in 0..<320 {
                autoreleasepool {
                    let down = i < 160
                    let start = CACurrentMediaTime()
                    drag(at: NSPoint(x: viewport.midX, y: down ? viewport.maxY + 80 : viewport.minY - 80))
                    let mid = CACurrentMediaTime()
                    window.displayIfNeeded()
                    CATransaction.flush()
                    let end = CACurrentMediaTime()
                    samples.append([
                        (end - start) * 1000, (mid - start) * 1000, abs(viewport.minY - top) / viewport.height,
                    ])
                    if selection.length > longest.length { longest = selection }
                }
            }
            interacting = false
            changedSelection()
            let safe = longest.length > 0 && longest.location == 0 && usesTextKit2
            let end = NSMaxRange(longest)
            let whole =
                end == doc.body.length || doc.body.rangeOfComposedCharacterSequence(at: end).location == end
            if !safe || !whole { print("Sweep failure", longest, whole, usesTextKit2, viewport) }
            return ["steps": samples, "end": end, "ok": safe && whole, "hits": hits.count]
        }

        private func paragraphPoint(_ desired: Int? = nil) -> (Int, NSPoint)? {
            for i in tiles.keys.sorted() {
                guard let tile = tiles[i], tile.piece.block >= 0,
                    case .paragraph = doc.blocks[tile.piece.block].kind,
                    let text = tile.texts.first, desired == nil || text.range.location == desired
                else { continue }
                let rect = text.convert(text.rect(at: text.range.location), to: page)
                let p = NSPoint(x: rect.minX + 0.2, y: rect.midY)
                if viewport.insetBy(dx: 0, dy: 36).contains(p), hit(p).0 == text.range.location {
                    return (text.range.location, p)
                }
            }
            return nil
        }

        // The application receives only a press, a drag to outside the clip and
        // a release. AppKit's own periodic tracking events generate all scrolls.
        public func holdDrag(backFrom: Int?, observer: @escaping () -> Void) -> [String: Any] {
            guard let window else { return [:] }
            let reverse = backFrom != nil
            jump(to: backFrom ?? 0, y: reverse ? 84 : 20, flash: false)
            let origin = viewport.minY
            guard let (from, p) = paragraphPoint(backFrom) else {
                print("NO START", backFrom ?? -1)
                return [:]
            }
            func event(_ type: NSEvent.EventType, _ location: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: page.convert(location, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let begin = event(.leftMouseDown, p)
            let edge = NSPoint(x: viewport.midX, y: reverse ? viewport.minY - 70 : viewport.maxY + 70)
            let start = CACurrentMediaTime()
            var expected: Int?
            var steps = [[Double]]()
            var posted = false
            var last = start
            dragSample = { [unowned self] cost in
                let now = CACurrentMediaTime()
                steps.append([cost, (now - last) * 1000, abs(self.viewport.minY - origin) / self.viewport.height])
                last = now
                observer()
                if posted { return }
                if reverse
                    ? self.viewport.minY < 1 : abs(self.viewport.minY - origin) >= 23 * self.viewport.height,
                    let (i, point) = self.paragraphPoint()
                {
                    expected = i
                    NSApp.postEvent(event(.leftMouseUp, point), atStart: true)
                    posted = true
                } else if now - start > 18 {
                    NSApp.postEvent(event(.leftMouseUp, p), atStart: true)
                    posted = true
                }
            }
            NSApp.postEvent(event(.leftMouseDragged, edge), atStart: true)
            page.mouseDown(with: begin)
            dragSample = nil
            let duration = CACurrentMediaTime() - start
            let expectedSteps = abs(viewport.minY - origin) / viewport.height
            guard let expected, expected == focus, base == from, selection.length > 0,
                !interacting, expectedSteps > 20, usesTextKit2
            else {
                print("DRAG FAILURE", from, base, expected ?? -1, focus, steps.count, expectedSteps)
                return [:]
            }
            return [
                "from": from, "to": expected, "screens": expectedSteps, "seconds": duration,
                "steps": steps, "utf16": selection.length,
            ]
        }
    }
#endif
