#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    struct SearchBenchmark {
        let desk: Desk
        let name: String
        let rounds: Int
        struct Corpus: Decodable { let terms: [String] }

        @MainActor func run() async throws {
            let manifest = try Data(contentsOf: Bundle.main.url(forResource: "search", withExtension: "json")!)
            let corpus = try JSONDecoder().decode([String: Corpus].self, from: manifest)
            guard let terms = corpus[name]?.terms, let doc = desk.doc else { exit(2) }
            let view = desk.reader
            func present() {
                desk.window?.displayIfNeeded()
                CATransaction.flush()
            }
            var readings = [[String: Any]]()
            let input = ProcessInfo.processInfo.environment["LEAF_FIND_INPUT"] == "1"
            let opened = CACurrentMediaTime()
            desk.showFind(true)
            if input {
                while (desk.window?.firstResponder as? NSTextView)?.isFieldEditor != true {
                    if CACurrentMediaTime() - opened > 2 {
                        let responder =
                            desk.window?.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "none"
                        FileHandle.standardError.write(
                            Data("focus timeout: \(responder), key \(desk.window?.isKeyWindow == true)".utf8))
                        exit(19)
                    }
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            }
            let focusMs = (CACurrentMediaTime() - opened) * 1000
            try await Task.sleep(nanoseconds: 120_000_000)
            func type(_ value: String) {
                if input {
                    guard let editor = desk.window?.firstResponder as? NSTextView, editor.isFieldEditor else {
                        exit(6)
                    }
                    if editor.string != value {
                        editor.insertText(
                            value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                    }
                    guard desk.query == value else { exit(7) }
                } else {
                    desk.query = value
                }
            }
            for _ in 0..<rounds {
                for (index, term) in terms.enumerated() {
                    type("")
                    view.jump(to: 0, flash: false)
                    present()
                    try await Task.sleep(nanoseconds: 25_000_000)
                    let baseline = Bench.memory()
                    let start = CACurrentMediaTime()
                    type(term)
                    var first = 0.0
                    var visible = false
                    while desk.searching {
                        try await Task.sleep(nanoseconds: 1_000_000)
                        if first == 0, let hit = desk.hits.first {
                            present()
                            first = (CACurrentMediaTime() - start) * 1000
                            visible = view.pointVisible(hit.location)
                        }
                        if CACurrentMediaTime() - start > 30 { exit(3) }
                    }
                    present()
                    let elapsed = (CACurrentMediaTime() - start) * 1000
                    guard let begin = desk.hits.first, let last = desk.hits.last else { exit(4) }
                    if first == 0 {
                        first = elapsed
                        visible = view.pointVisible(begin.location)
                    }
                    if index == 1, ProcessInfo.processInfo.environment["LEAF_SCREEN"] != nil {
                        try await Task.sleep(nanoseconds: 250_000_000)
                        present()
                        Bench.shared.capture(desk)
                    }
                    let counted = Bench.memory()
                    let navigate = CACurrentMediaTime()
                    desk.next(-1)
                    present()
                    let lastMs = (CACurrentMediaTime() - navigate) * 1000
                    let atEnd = desk.match == desk.hits.count - 1 && view.pointVisible(last.location)
                    desk.next(1)
                    present()
                    let wrapped = desk.match == 0 && view.pointVisible(begin.location)
                    let row: [String: Any] = [
                        "index": index, "firstMs": first, "countMs": elapsed, "previousMs": lastMs,
                        "firstVisible": visible, "lastVisible": atEnd, "wrapped": wrapped,
                        "count": desk.hits.count, "indexBytes": desk.hits.storageBytes,
                        "beforeMiB": baseline, "countedMiB": counted, "peakMiB": Bench.memory(peak: true),
                        "textKit2": view.usesTextKit2, "sameRevision": doc.revision == desk.doc?.revision,
                    ]
                    readings.append(row)
                }
            }
            var flow = false
            if input && (name == "C02" || name == "C03") {
                func waitForCount() async throws {
                    for _ in 0..<2000 {
                        if !desk.searching { return }
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    exit(8)
                }
                type("")
                guard let editor = desk.window?.firstResponder as? NSTextView else { exit(9) }
                editor.setMarkedText(
                    "chang", selectedRange: NSRange(location: 5, length: 0),
                    replacementRange: NSRange(location: 0, length: 0))
                try await Task.sleep(nanoseconds: 75_000_000)
                guard editor.hasMarkedText(), desk.query.isEmpty, !desk.searching else { exit(10) }
                editor.insertText("长文", replacementRange: editor.markedRange())
                try await waitForCount()
                guard desk.query == "长文", !desk.hits.isEmpty else { exit(11) }
                type("MEASUREMENTS")
                desk.exact = true
                try await waitForCount()
                guard desk.hits.isEmpty else { exit(12) }
                desk.exact = false
                desk.next(-1)
                try await waitForCount()
                guard desk.hits.count > 1, desk.match == desk.hits.count - 1,
                    view.pointVisible(desk.hits.last!.location)
                else { exit(13) }
                type("guide.md")
                try await waitForCount()
                guard desk.hits.isEmpty else { exit(14) }
                desk.toggleMode()
                desk.next(-1)
                try await waitForCount()
                guard desk.source, desk.hits.count == doc.headings.count - 2, desk.match == desk.hits.count - 1,
                    view.pointVisible(desk.hits.last!.location)
                else { exit(15) }
                desk.toggleMode()
                try await waitForCount()
                guard !desk.source && desk.hits.isEmpty else { exit(16) }
                for i in 0..<100 { type(i.isMultiple(of: 2) ? "a" : "长文") }
                try await Task.sleep(nanoseconds: 48_000_000)
                type("GLIDE-END")
                try await waitForCount()
                try await Task.sleep(nanoseconds: 120_000_000)
                guard desk.hits.count == 1, view.pointVisible(desk.hits[0].location), desk.progress > 95 else {
                    exit(17)
                }
                let section = desk.section
                view.jump(to: 0, flash: false)
                view.jump(to: desk.hits[0].location, flash: false)
                try await Task.sleep(nanoseconds: 75_000_000)
                guard desk.progress > 95, section != nil, desk.section == section else { exit(18) }
                flow = true
            }
            desk.showFind(false)
            try await Task.sleep(nanoseconds: 200_000_000)
            let info: [String: Any] = [
                "name": name, "focusMs": focusMs, "input": input, "flow": flow, "rows": readings,
                "peakMiB": Bench.memory(peak: true),
                "afterDismissMiB": Bench.memory(), "released": desk.hits.isEmpty,
            ]
            print("FIND " + String(decoding: try JSONSerialization.data(withJSONObject: info), as: UTF8.self))
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
