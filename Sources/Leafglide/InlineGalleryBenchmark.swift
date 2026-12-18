#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct InlineGalleryBenchmark {
        let desk: Desk
        func run(_ mode: String) async {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent("gallery.md")
                let name = "vault731.png"
                let file = folder.appendingPathComponent(name)
                if mode != "missing", let image = Bundle.main.url(forResource: "good", withExtension: "png") {
                    try FileManager.default.copyItem(at: image, to: file)
                }
                let n = mode == "long" ? 32000 : 3000
                let base = mode == "remote" ? "https://example.invalid/" : ""
                let alt = mode == "fallback" || mode == "long" ? "" : "图"
                let address = base + name
                let item = mode == "html" ? "<img src=\"\(name)\" alt=\"图\">" : "![\(alt)](\(address))"
                let suffix = mode == "long" ? String(repeating: "a", count: 9_400_000) + "\n\n" : ""
                let distinct = mode == "distinct"
                var gallery = ""
                if distinct {
                    for i in 0..<n {
                        let leaf = "\(i)-" + name
                        try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(leaf))
                        gallery += "![图](\(leaf))"
                    }
                } else {
                    gallery = String(repeating: item, count: n)
                }
                let contents =
                    gallery
                    + "\n\n**after** 图 \(name)\n\n" + suffix + "END-GLIDE"
                try Data(contents.utf8).write(to: url)
                let driver = ModeBenchmark(desk: desk)
                var record = [String: Double]()
                func ms(_ since: Double) -> Double { (CACurrentMediaTime() - since) * 1000 }
                let start = CACurrentMediaTime()
                desk.open(Reference(url))
                try await driver.wait { desk.doc?.source.url == url }
                let view = desk.reader
                guard let doc = desk.doc, !desk.library.style.remote else { throw ModeBenchmark.Issue.hit }
                record["openMs"] = ms(start)
                record["bytes"] = Double(doc.source.size)
                record["count"] = Double(n)
                record["parserPeak"] = Bench.shared.workerPeak
                func settle(_ label: String, _ time: Double) async throws {
                    try await driver.wait { view.mediaState.pending == 0 }
                    record[label + "Ms"] = ms(time)
                    let (slots, perTile, images) = view.inlineCounts
                    record[label + "Slots"] = Double(slots)
                    record[label + "Max"] = Double(perTile)
                    record[label + "Images"] = Double(images)
                    record[label + "Live"] = Bench.memory()
                }
                try await settle("first", start)
                let middle = n / 2 * (alt.isEmpty ? name.utf16.count : 1)
                let jump = CACurrentMediaTime()
                view.jump(to: middle, flash: false)
                try await settle("jump", jump)
                record["middleVisible"] = view.pointVisible(middle) ? 1 : 0
                var elapsed = [Double]()
                var cachePeak = 0
                var maxSlots = 0
                var missing = 0
                for _ in 0..<(distinct ? 600 : 24) {
                    let t = CACurrentMediaTime()
                    let clip = view.scrollView.contentView
                    clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 92))
                    view.scrollView.reflectScrolledClipView(clip)
                    try await driver.wait { view.mediaState.pending == 0 }
                    elapsed.append(ms(t))
                    if distinct {
                        let (slots, _, images) = view.inlineCounts
                        missing += slots - images
                        maxSlots = max(maxSlots, slots)
                        cachePeak = max(cachePeak, ReadingView.cachedPixelsBytes)
                    }
                    try await Task.sleep(nanoseconds: 8_000_000)
                }
                if distinct {
                    record["steps"] = Double(elapsed.count)
                    record["scrollP95"] = elapsed.sorted()[elapsed.count * 95 / 100 - 1]
                    record["scrollSlow"] = Double(elapsed.filter { $0 > 1000.0 / 60 }.count)
                    record["scrollTailLive"] = Bench.memory()
                    var back = [Double]()
                    for _ in 0..<240 {
                        let t = CACurrentMediaTime()
                        let clip = view.scrollView.contentView
                        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY - 92))
                        view.scrollView.reflectScrolledClipView(clip)
                        try await driver.wait { view.mediaState.pending == 0 }
                        back.append(ms(t))
                        let (slots, _, images) = view.inlineCounts
                        missing += slots - images
                        maxSlots = max(maxSlots, slots)
                        cachePeak = max(cachePeak, ReadingView.cachedPixelsBytes)
                        try await Task.sleep(nanoseconds: 8_000_000)
                    }
                    record["missing"] = Double(missing)
                    record["maxSlots"] = Double(maxSlots)
                    record["cachePeak"] = Double(cachePeak)
                    record["returnMean"] = back.reduce(0, +) / Double(back.count)
                    record["returnP95"] = back.sorted()[back.count * 95 / 100 - 1]
                    record["returnMax"] = back.max()
                    record["returnSlow"] = Double(back.filter { $0 > 1000.0 / 60 }.count)
                    record["returnLive"] = Bench.memory()
                }
                record["scrollMax"] = elapsed.max()
                record["scrollMean"] = elapsed.reduce(0, +) / Double(elapsed.count)
                desk.showFind(true)
                func find(_ query: String, key: String) async throws {
                    let began = CACurrentMediaTime()
                    desk.query = query
                    try await driver.wait { !desk.searching }
                    record[key] = Double(desk.hits.count)
                    record[key + "Ms"] = ms(began)
                }
                try await find(name, key: "filename")
                try await find("731", key: "number")
                try await find("图", key: "alt")
                try await find("END-GLIDE", key: "end")
                record["endVisible"] = desk.hits.first.map { view.pointVisible($0.location) ? 1 : 0 } ?? 0
                let expected = String(repeating: alt.isEmpty ? name : alt, count: n)
                record["copy"] = doc.copy(NSRange(location: 0, length: expected.utf16.count)) == expected ? 1 : 0
                desk.toggleMode()
                try await find(name, key: "source")
                desk.toggleMode()
                try await driver.wait { !desk.searching }
                record["back"] = Double(desk.hits.count)
                record["peak"] = Bench.memory(peak: true)
                desk.showFind(false)
                desk.close(desk.active)
                try await driver.wait { ReadingView.queuedWork.allSatisfy { $0 == 0 } }
                record["cachedAfterClose"] = Double(ReadingView.cachedPixelsBytes)
                try FileManager.default.removeItem(at: folder)
                print(
                    "INLINE", mode,
                    String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                print("INLINE_ERROR", mode, error)
                fflush(stdout)
                exit(2)
            }
        }
    }
#endif
