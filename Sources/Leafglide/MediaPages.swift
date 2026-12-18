#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    extension MediaBenchmark {
        @MainActor func probe() async throws {
            let view = desk.reader
            func present() {
                desk.window?.contentView?.layoutSubtreeIfNeeded()
                desk.window?.displayIfNeeded()
                CATransaction.flush()
            }
            func run(_ name: String, _ action: () -> Void) async throws {
                MediaProbe.begin()
                let start = CACurrentMediaTime()
                action()
                present()
                let first = (CACurrentMediaTime() - start) * 1000
                var visible: Double?
                repeat {
                    if visible == nil, !view.visibleMedia.isEmpty,
                        Set(view.visibleMedia).isSubset(of: Set(view.mountedFigures.keys))
                    {
                        visible = (CACurrentMediaTime() - start) * 1000
                    }
                    if !MediaProbe.isBusy && view.mediaState.pending == 0 { break }
                    try await Task.sleep(nanoseconds: 2_000_000)
                    present()
                    precondition(CACurrentMediaTime() - start < 15)
                } while true
                let ready = (CACurrentMediaTime() - start) * 1000
                try await Task.sleep(nanoseconds: 25_000_000)
                present()
                let images = view.mountedFigures
                let indices = view.visibleMedia
                rows.append([
                    "name": name, "firstMs": first, "visibleMs": visible ?? -1, "settledMs": ready,
                    "visible": indices, "mounted": images.keys.sorted(),
                    "jobs": MediaProbe.jobs, "MiB": Bench.memory(),
                    "success": !indices.isEmpty && indices.allSatisfy { images[$0] != nil }
                        && view.mediaState.pending == 0,
                ])
            }
            let style = ReadingStyle()
            if mode == "proof" {
                for dark in [false, true] {
                    var s = style
                    s.dark = dark
                    var images = [NSImage]()
                    for (name, snapshot) in jobs {
                        try await run(name) {
                            view.show(snapshot, source: false, style: s, anchor: nil, restore: true)
                        }
                        guard let image = view.mountedFigures[0] else { exit(4) }
                        rows[rows.count - 1]["size"] = [image.size.width, image.size.height]
                        rows[rows.count - 1]["pixels"] = image.representations.map {
                            [$0.pixelsWide, $0.pixelsHigh]
                        }
                        images.append(image)
                    }
                    let png = sheet(images, dark: dark)
                    print("SHEET", dark ? "dark" : "light", png.base64EncodedString())
                    fflush(stdout)
                }
            } else if mode == "errors" {
                let valid = jobs[0].1
                func display(_ snapshot: Snapshot) {
                    view.show(snapshot, source: false, style: style, anchor: nil, restore: true)
                }
                let timeoutPage = try MarkdownAdapter.parse(
                    Source(
                        Data(
                            """
                            ```mermaid
                            flowchart LR
                            Start --> End
                            ```

                            ```mermaid
                            flowchart LR
                            Read --> Copy
                            ```

                            GLIDE-END
                            """.utf8), url: full.source.url))
                MediaProbe.stallNext = true
                var responseMs = 0.0
                try await run("timeout") {
                    display(timeoutPage)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        let start = CACurrentMediaTime()
                        let matches = Search.matches(in: timeoutPage.body, query: "GLIDE-END")
                        view.search(matches, index: 0, jump: true)
                        present()
                        precondition(matches.count == 1 && view.pointVisible(matches[0].location))
                        responseMs = (CACurrentMediaTime() - start) * 1000
                    }
                }
                precondition(responseMs > 0 && timeoutPage.copy().contains("Start --> End"))
                rows[rows.count - 1]["findMs"] = responseMs
                for i in 1...3 {
                    let broken = try MarkdownAdapter.parse(
                        Source(Data("```mermaid\nflowchart LR\nA\(i) [ [\n```".utf8), url: full.source.url))
                    try await run("failure-\(i)") { display(broken) }
                }
                try await run("paused") { display(valid) }
                try await run("retry") { precondition(view.retryVisibleDiagram()) }
                let image = view.mountedFigures[0]
                try await Task.sleep(nanoseconds: 1_000_000_000)
                present()
                precondition(image != nil && image === view.mountedFigures[0])
            } else {
                let graphs = (0..<4).map { "```mermaid\nflowchart LR\nStep\($0) --> Done\($0)\n```" }
                let compact = try MarkdownAdapter.parse(
                    Source(Data(graphs.joined(separator: "\n\n").utf8), url: full.source.url))
                let joined = graphs.joined(separator: "\n\n")
                func revision(_ source: String) throws -> Snapshot {
                    try MarkdownAdapter.parse(Source(Data(source.utf8), url: full.source.url))
                }
                let revised = try revision(joined + "\n\nA new paragraph.")
                let changed = try revision(joined.replacingOccurrences(of: "Step2", with: "Changed"))
                let copies = try (0..<10).map { try revision(joined + "\n\nSaved \($0)") }
                for round in 0..<Bench.shared.count {
                    ReadingView.clearMedia()
                    try await run("page") {
                        view.show(full, source: false, style: style, anchor: nil, restore: true)
                    }
                    for i in [3, 6, 8, 14, 0] {
                        try await run("block-\(i)") { view.jump(to: full.blocks[i].range.location, flash: false) }
                    }
                    ReadingView.clearMedia()
                    try await run("four") {
                        view.show(compact, source: false, style: style, anchor: nil, restore: true)
                    }
                    try await run("cached") {
                        view.show(compact, source: false, style: style, anchor: nil, restore: true)
                    }
                    var dark = style
                    dark.dark = true
                    try await run("dark") {
                        view.show(compact, source: false, style: dark, anchor: nil, restore: true)
                    }
                    try await run("light") {
                        view.show(compact, source: false, style: style, anchor: nil, restore: true)
                    }
                    let original = view.mountedFigures
                    func reused() -> [Int] {
                        view.mountedFigures.compactMap { original[$0.key] === $0.value ? $0.key : nil }.sorted()
                    }
                    try await run("paragraph") {
                        view.show(revised, source: false, style: style, anchor: nil, restore: true)
                    }
                    rows[rows.count - 1]["reused"] = reused()
                    try await run("oneChanged") {
                        view.show(changed, source: false, style: style, anchor: nil, restore: true)
                    }
                    rows[rows.count - 1]["reused"] = reused()
                    var custom = style
                    custom.font = "Georgia"
                    try await run("font") {
                        view.show(changed, source: false, style: custom, anchor: nil, restore: true)
                    }
                    ReadingView.clearMedia()
                    try await run("burst") {
                        for revision in copies {
                            view.show(revision, source: false, style: style, anchor: nil, restore: true)
                        }
                    }
                    if round == 0 {
                        ReadingView.clearMedia()
                        try await run("cutover") {
                            view.show(full, source: false, style: style, anchor: nil, restore: true)
                            view.show(compact, source: false, style: style, anchor: nil, restore: true)
                        }
                    }
                }
            }
            print("MEDIA " + String(decoding: try JSONSerialization.data(withJSONObject: rows), as: UTF8.self))
            fflush(stdout)
            NSApp.terminate(nil)
        }

        // Contact sheet drawn from the exact images attached to mounted buttons and text runs.
        @MainActor private func sheet(_ images: [NSImage], dark: Bool) -> Data {
            let w = 1200
            let h = 1740
            let b = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)!
            (dark ? NSColor(white: 0.112, alpha: 1) : .white).setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            for (i, image) in images.enumerated() {
                let graph = i < 8
                let cell: NSRect
                if graph {
                    cell = NSRect(x: 600 * (i % 2), y: h - 330 * (1 + i / 2), width: 600, height: 330)
                } else {
                    cell = NSRect(x: 400 * ((i - 8) % 3), y: 280 - 140 * ((i - 8) / 3), width: 400, height: 140)
                }
                let scale = min(
                    (cell.width - 30) / image.size.width, (cell.height - 24) / image.size.height, graph ? 1 : 2)
                let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(
                    in: NSRect(
                        x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width,
                        height: size.height))
            }
            NSGraphicsContext.restoreGraphicsState()
            return b.representation(using: .png, properties: [:])!
        }
    }
#endif
