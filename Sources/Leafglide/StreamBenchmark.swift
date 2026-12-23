#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// Exercise the real watcher using only disposable copies from the bundle.
    @MainActor struct StreamBenchmark {
        let desk: Desk
        let name: String
        let mode: String
        let count: Int
        func fail(_ reason: String) -> Never {
            print("STREAM_FAIL", reason, desk.readCount, desk.parseCount, desk.pending, desk.busy)
            fflush(stdout)
            exit(5)
        }
        nonisolated static func marker(_ i: Int) -> String { String(format: "\n\nS%04d", i) }
        nonisolated static func stream(_ file: URL, _ mode: String, _ count: Int, _ start: Double) throws
            -> [Double]
        {
            var timestamps = [Double]()
            var contents = mode == "atomic" || mode == "rewrite" ? try Data(contentsOf: file) : Data()
            for i in 1...count {
                let wait = start + Double(i - 1) * 0.1 - CACurrentMediaTime()
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                try autoreleasepool {
                    let bytes = Data((mode == "navigate" ? String(format: "\n\n## S%04d", i) : marker(i)).utf8)
                    if mode == "atomic" || mode == "rewrite" {
                        if mode == "rewrite" && i > 1 { contents.removeLast(bytes.count) }
                        contents.append(bytes)
                        try contents.write(to: file, options: .atomic)
                    } else {
                        let handle = try FileHandle(forWritingTo: file)
                        defer { try? handle.close() }
                        try handle.seekToEnd()
                        try handle.write(contentsOf: bytes)
                    }
                }
                timestamps.append(CACurrentMediaTime())
            }
            return timestamps
        }
        func run() async {
            do { try await exercise() } catch { fail("io") }
            NSApp.terminate(nil)
        }
        func exercise() async throws {
            guard ["C01", "C02", "C03", "C04", "C06"].contains(name), (30...150).contains(count),
                ["append", "atomic", "stay", "selection", "rewrite", "opening", "navigate"].contains(mode),
                let original = Bundle.main.url(forResource: name, withExtension: "md")
            else { fail("fixture") }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("持续保存.md")
            try FileManager.default.copyItem(at: original, to: file)
            let (mode, count) = (self.mode, self.count)
            let opening = mode == "opening"
            let launch = CACurrentMediaTime()
            let startEarly = launch + 0.04
            let earlyWriter =
                opening
                ? Task.detached(priority: .userInitiated) { try Self.stream(file, mode, count, startEarly) } : nil
            desk.open(Reference(file))
            while desk.doc == nil || desk.reader.visibleAnchor == nil {
                if CACurrentMediaTime() - launch > Double(count) * 0.1 + 6 { fail("open") }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let firstVisible = CACurrentMediaTime() - launch
            try await Task.sleep(nanoseconds: 150_000_000)
            let protected = mode == "selection"
            let navigation = mode == "navigate"
            let follow = mode != "stay" && !protected && !navigation
            desk.active.follow = follow
            if follow {
                desk.reader.bottom()
            } else if protected {
                desk.reader.selectAll(true)
            } else {
                let h = desk.doc!.headings
                desk.reader.goToHeading(h[h.count / 2].block)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
            if navigation {
                desk.openOutlineSearch()
                try await Task.sleep(nanoseconds: 100_000_000)
                guard let editor = desk.window?.firstResponder as? NSTextView, editor.isFieldEditor else { fail("focus") }
                editor.insertText("S0", replacementRange: NSRange(location: 0, length: 0))
            }
            var checks = 0
            let anchor = desk.reader.visibleAnchor!
            let initial = desk.doc!.revision
            let baseSize = try original.resourceValues(forKeys: [.fileSizeKey]).fileSize!
            var current = initial
            let baseMiB = Bench.memory()
            let baseParses = desk.parseCount
            let start = opening ? startEarly : CACurrentMediaTime() + 0.1
            let writer =
                earlyWriter
                ?? Task.detached(priority: .userInitiated) { try Self.stream(file, mode, count, start) }
            if opening && desk.doc!.source.size > baseSize { current = UUID() }
            var events = [[Double]]()
            var times = [Double]()
            var activeSamples = 0
            var last = CACurrentMediaTime()
            var pending = false
            var released = false
            var positionError: Double = 0
            var heights = [CGFloat]()
            var captured = false
            while true {
                let now = CACurrentMediaTime()
                times.append((now - last) * 1000)
                last = now
                guard now - start < Double(count) * 0.1 + 7, let doc = desk.doc, desk.error.isEmpty,
                    desk.reader.usesTextKit2
                else { fail("timeout or error") }
                if desk.loading {
                    activeSamples += 1
                    if !captured, ProcessInfo.processInfo.environment["LEAF_SCREEN"] != nil {
                        captured = true
                        Bench.shared.capture(desk)
                    }
                }
                heights.append(desk.reader.frame.height)
                if protected && !released {
                    guard current == doc.revision, desk.busy else { fail("premature commit") }
                    if desk.pending { pending = true }
                    if desk.staged?.source.text.hasSuffix(Self.marker(count)) == true {
                        guard desk.reader.selectedText == doc.copy() else { fail("mixed selection") }
                        released = true
                        desk.reader.escapeForCheck()
                    }
                }
                if current != doc.revision {
                    current = doc.revision
                    desk.window?.contentView?.layoutSubtreeIfNeeded()
                    desk.window?.displayIfNeeded()
                    CATransaction.flush()
                    let end = String(doc.source.text.suffix(5))
                    guard let i = Int(end.dropFirst()), end.first == "S", i > Int(events.last?.first ?? 0),
                        i <= count,
                        doc.source.size == baseSize + (Self.marker(i).utf8.count + (navigation ? 3 : 0))
                            * (mode == "rewrite" ? 1 : i),
                        doc.body.hasSuffix(end)
                    else { fail("unexpected version") }
                    if follow && (!desk.active.follow || !desk.reader.pointVisible(doc.body.length - 1)) {
                        fail("tail")
                    }
                    if navigation {
                        for _ in 0..<100 {
                            if !desk.filteringOutline, desk.outline.matchRows.count == i { break }
                            try await Task.sleep(nanoseconds: 2_000_000)
                        }
                        guard desk.outlineSearchVisible, desk.outline.matchRows.count == i,
                            (desk.window?.firstResponder as? NSTextView)?.string == "S0", i >= 3
                        else { fail("lost query") }
                        if checks == 0 { desk.moveOutlineMatch(.shift(2)) }
                        guard desk.outlineMatch == 2, let row = desk.outlineCursor,
                            desk.outline[row].id == "s0003" else {
                            fail("moved selection")
                        }
                        checks += 1
                        if i == count {
                            desk.chooseOutlineMatch()
                            guard desk.jump == nil, let target = desk.headingIndex,
                                doc.headings[target].title == "S0003",
                                desk.reader.pointVisible(doc.blocks[doc.headings[target].block].range.location)
                            else { fail("jump") }
                        }
                    }
                    if mode == "stay" {
                        guard let visible = desk.reader.visibleAnchor,
                            desk.reader.pointVisible(doc.restore(anchor))
                        else { fail("anchor") }
                        positionError = max(positionError, abs(visible.y - anchor.y))
                    }
                    events.append([Double(i), CACurrentMediaTime() - start, Bench.memory()])
                    if i == count { break }
                }
                try await Task.sleep(nanoseconds: 8_000_000)
            }
            let saves = try await writer.value.map { $0 - start }
            try await Task.sleep(nanoseconds: 520_000_000)
            guard desk.doc?.revision == current, desk.parseJob == nil, !desk.pending, !desk.busy,
                desk.error.isEmpty,
                !protected || (released && pending), desk.doc?.source.digest == (try FileReader.read(file)).digest
            else { fail("latest") }
            let peak = Bench.memory(peak: true)
            let worker = Bench.shared.workerPeak
            let parses = desk.parseCount - baseParses
            desk.close(desk.active)
            try await Task.sleep(nanoseconds: 400_000_000)
            guard desk.doc == nil else { fail("close") }
            let data: [String: Any] = [
                "fixture": name, "mode": mode, "saves": saves, "events": events, "parses": parses,
                "initial": baseMiB, "peak": peak, "worker": worker, "closed": Bench.memory(),
                "jumpChecks": checks, "loadingSamples": activeSamples, "firstVisible": firstVisible,
                "anchorError": positionError, "heightChange": heights.max()! - heights.min()!,
                "gapMs": times.max()!, "p95Ms": times.sorted()[times.count * 95 / 100],
            ]
            print("STREAM_OK", String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self))
            fflush(stdout)
        }
    }
#endif
