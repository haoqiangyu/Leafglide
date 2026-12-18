#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// Start with a mounted reader, then commit individual pre-parsed C12 blocks.
    /// Readiness requires a mounted bitmap or a native text attachment.
    final class MediaBenchmark {
        let desk: Desk
        let mode: String
        let full: Snapshot
        var jobs = [(String, Snapshot)]()
        var index = 0
        var began = 0.0
        var rows = [[String: Any]]()
        init(desk: Desk, mode: String, rounds: Int) throws {
            self.desk = desk
            self.mode = mode
            let fixture = ProcessInfo.processInfo.environment["LEAF_MEDIA_LARGE"] == "1" ? "C12-L" : "C12-N"
            let url = Bundle.main.url(forResource: fixture, withExtension: "md")!
            let original = try FileReader.read(url)
            let doc = try MarkdownAdapter.parse(original)
            full = doc
            for b in doc.blocks {
                switch b.kind {
                case .diagram(let source):
                    let name = String(source.prefix { !$0.isWhitespace })
                    let raw = "```mermaid\n" + source + "```"
                    jobs.append((name, try MarkdownAdapter.parse(Source(Data(raw.utf8), url: url))))
                case .formula(let formula):
                    let raw = "$$" + formula + "$$"
                    jobs.append(
                        ("math-\(jobs.count-7)", try MarkdownAdapter.parse(Source(Data(raw.utf8), url: url))))
                default: fatalError("Unexpected fixture block")
                }
            }
            precondition(jobs.count == 17)
            if ["proof", "pages", "steady", "errors"].contains(mode) { return }
            if mode == "cold" {
                let i = (Int(ProcessInfo.processInfo.environment["LEAF_GRAPH"] ?? "") ?? 0) % 8
                jobs = [jobs[i]]
            } else {
                let base = jobs
                jobs = Array(repeating: base, count: rounds).flatMap { $0 }
                if mode == "memory" {
                    jobs.insert(("viewport", doc), at: 0)
                } else {
                    jobs.insert(("warmup", base[0].1), at: 0)
                }
                let invalid = try MarkdownAdapter.parse(
                    FileReader.read(Bundle.main.url(forResource: "C12-E", withExtension: "md")!))
                jobs.append(("fallback", invalid))
                jobs.append(("recovery", base[0].1))
            }
        }
        func start() {
            if ["proof", "pages", "steady", "errors"].contains(mode) {
                Task { @MainActor in
                    do {
                        if self.mode == "steady" { try await self.steady() } else { try await self.probe() }
                    } catch {
                        print(error)
                        exit(20)
                    }
                }
                return
            }
            print("STAGE core \(Bench.memory())")
            fflush(stdout)
            DispatchQueue.main.asyncAfter(deadline: .now() + (mode == "memory" ? 1.0 : 0.02)) { self.next() }
        }
        private func next() {
            if index == jobs.count {
                print(
                    "MEDIA " + String(decoding: try! JSONSerialization.data(withJSONObject: rows), as: UTF8.self))
                fflush(stdout)
                if mode == "memory" {
                    desk.close(desk.active)
                    print("STAGE closed \(Bench.memory())")
                    fflush(stdout)
                    for delay in [30, 60] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + Double(delay)) {
                            print("STAGE after\(delay) \(Bench.memory())")
                            fflush(stdout)
                            if delay == 60 { NSApp.terminate(nil) }
                        }
                    }
                } else {
                    NSApp.terminate(nil)
                }
                return
            }
            let (_, snapshot) = jobs[index]
            ReadingView.clearMedia()
            desk.active.place?.anchor = nil
            began = CACurrentMediaTime()
            desk.commit(snapshot)
            inspect()
        }
        private func inspect() {
            let state = desk.reader.mediaState
            if state.pending > 0 {
                precondition(CACurrentMediaTime() - began < 20)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.002) { self.inspect() }
                return
            }
            desk.window?.displayIfNeeded()
            CATransaction.flush()
            let ms = (CACurrentMediaTime() - began) * 1000
            let (name, doc) = jobs[index]
            let valid: Bool
            switch name {
            case "fallback":
                valid = state.graphs == 0 && doc.copy().contains("flowchart") && doc.copy().contains("unknown")
            case "viewport": valid = state.graphs > 0
            default: valid = name.hasPrefix("math-") ? state.formulas == 1 : state.graphs == 1
            }
            rows.append([
                "name": name, "ms": ms, "success": valid, "graphs": state.graphs,
                "formulas": state.formulas, "footprintMiB": Bench.memory(),
            ])
            if mode == "memory" {
                print("STAGE \(name) \(Bench.memory())")
                fflush(stdout)
            }
            index += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + (name == "viewport" ? 5.0 : 0.012)) { self.next() }
        }
    }
#endif
