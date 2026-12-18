#if LEAF_BENCH
    import AppKit
    import QuartzCore
    import ReaderRendering

    // Drive the same clip view and layout notifications as a trackpad scroll.
    // Record the display link separately from CPU work and avoid synthesized input.
    final class ScrollBenchmark: NSObject {
        let desk: Desk
        let name: String
        let rate: Int
        var first: Double?, last: Double?, previous: Double?
        var rows: [[Double]] = []
        var stages: [[Double]] = []
        var travelled: CGFloat = 0
        var warmup = 12
        init(desk: Desk, name: String, rate: Int) {
            self.desk = desk
            self.name = name
            self.rate = rate
        }
        func start() {
            NSApp.activate(ignoringOtherApps: true)
            desk.window?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                if self.rows.isEmpty {
                    let visible = self.desk.window?.occlusionState.contains(.visible) == true
                    print("DISPLAY paused", "visible", visible, "active", NSApp.isActive)
                    fflush(stdout)
                    exit(4)
                }
            }
            let link = desk.reader.scrollView.displayLink(target: self, selector: #selector(step(_:)))
            let hz = Float(rate)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: hz, maximum: hz, preferred: hz)
            link.add(to: .main, forMode: .common)
        }
        @objc private func step(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            if warmup > 0 {
                warmup -= 1
                last = link.targetTimestamp
                previous = now
                return
            }
            let dt = link.targetTimestamp - (last ?? link.timestamp)
            let interval = now - (previous ?? now)
            previous = now
            last = link.targetTimestamp
            if first == nil { first = link.targetTimestamp }
            let elapsed = link.targetTimestamp - first!
            // Fixed 8-second trajectory. First half goes down, second half returns.
            let t = max(0, min(4, min(elapsed, 8 - elapsed)))
            let distance = t < 2 ? 1200 * t : 2400 + (t - 2) * 3600
            let view = desk.reader
            let clip = view.scrollView.contentView
            let startY = clip.bounds.minY
            let draws = view.glyphDraws, created = view.tileCount, time = view.tileTime
            let text = view.reusedText, rowsReused = view.reusedRows
            clip.scroll(to: NSPoint(x: 0, y: max(0, startY + distance.rounded() - travelled)))
            view.scrollView.reflectScrolledClipView(clip)
            travelled = distance.rounded()
            let moved = CACurrentMediaTime()
            desk.window?.displayIfNeeded()
            let drawn = CACurrentMediaTime()
            CATransaction.flush()
            let work = CACurrentMediaTime() - now
            rows.append([dt * 1000, interval * 1000, work * 1000, clip.bounds.minY])
            stages.append([
                (moved - now) * 1000, (drawn - moved) * 1000, work * 1000 - (drawn - now) * 1000,
                1000 * (view.tileTime - time), Double(view.tileCount - created), Double(view.reusedText - text),
                Double(view.reusedRows - rowsReused), Double(view.glyphDraws - draws), Double(view.liveRuns),
                Double(view.bandCount), Double(view.rowCount),
            ])
            if elapsed >= 8 {
                link.invalidate()
                let info: [String: Any] = [
                    "fixture": name, "requestedHz": rate, "textKit2": view.usesTextKit2,
                    "maxHz": desk.window?.screen?.maximumFramesPerSecond ?? 0,
                    "scale": desk.window?.backingScaleFactor ?? 0,
                    "columns": ["targetIntervalMs", "callbackIntervalMs", "workMs", "offsetPt"],
                    "stages": stages,
                    "stageNames": [
                        "moveMs", "drawMs", "commitMs", "layoutMs", "created", "reusedText",
                        "reusedRows", "glyphDraws", "runs", "bands", "rows",
                    ],
                    "samples": rows, "scrollMiB": Bench.memory(), "peakMiB": Bench.memory(peak: true),
                ]
                print(
                    "TRACE " + String(decoding: try! JSONSerialization.data(withJSONObject: info), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            }
        }
    }
#endif
