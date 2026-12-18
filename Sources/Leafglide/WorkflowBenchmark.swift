#if LEAF_BENCH
    import AppKit
    import ReaderCore

    /// Exercise production async find, outline, and file-change paths. Only this
    /// benchmark target writes, exclusively under a fresh sandbox temp directory.
    final class WorkflowBenchmark {
        let desk: Desk
        let name: String
        let rounds: Int
        let folder: URL
        let file: URL
        let original: Data
        var round = 0
        var searchStart: Double?
        var searchTimes = [Double]()
        var jumpTimes = [Double]()
        var updateTimes = [Double]()
        var updateStart: Double?
        var expected = ""
        var savedAnchor: Anchor?
        var inUpdate = false

        init(desk: Desk, name: String, rounds: Int) throws {
            self.desk = desk
            self.name = name
            self.rounds = rounds
            guard ["C01", "C02", "C03"].contains(name),
                let source = Bundle.main.url(forResource: name, withExtension: "md")
            else { throw Failure.missing }
            original = try Data(contentsOf: source)
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            file = folder.appendingPathComponent("混合文档 100%.md")
            try original.write(to: file)
        }
        func start() {
            desk.open(Reference(file))
        }
        private func present() {
            desk.window?.displayIfNeeded()
            CATransaction.flush()
        }
        func ready() {
            guard let doc = desk.doc else { return }
            present()
            if inUpdate {
                guard let start = updateStart, doc.source.text.hasPrefix(expected) else { return }
                let elapsed = (CACurrentMediaTime() - start) * 1000
                updateStart = nil
                guard desk.reader.visibleAnchor?.fingerprint == savedAnchor?.fingerprint,
                    abs((desk.reader.visibleAnchor?.y ?? 0) - (savedAnchor?.y ?? 0)) <= 24
                else {
                    fatalError("Unstable reading anchor after revision \(updateTimes.count)")
                }
                updateTimes.append(elapsed)
                print("REFRESH \(name) \(updateTimes.count) \(elapsed)")
                fflush(stdout)
                if updateTimes.count == rounds {
                    finish()
                    return
                }
                later { self.save() }
            } else {
                desk.showFind(true)
                later { self.find() }
            }
        }
        func later(_ body: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: body)
        }
        private func find() {
            searchStart = CACurrentMediaTime()
            desk.query = "GLIDE-END"
        }
        func counted() {
            guard let start = searchStart else { return }
            searchStart = nil
            DispatchQueue.main.async {
                self.present()
                let elapsed = (CACurrentMediaTime() - start) * 1000
                precondition(self.desk.hits.count == 1 && self.desk.reader.visibleAnchor!.progress > 0.95)
                self.searchTimes.append(elapsed)
                self.desk.query = ""
                self.desk.reader.jump(to: 0, flash: false)
                self.later { self.jump() }
            }
        }
        private func jump() {
            guard let heading = desk.outline.last, heading.id == "end" else { fatalError("Heading missing") }
            let start = CACurrentMediaTime()
            desk.record()
            desk.reader.goToHeading(heading.block)
            desk.reader.takeFocus()
            DispatchQueue.main.async {
                self.present()
                let elapsed = (CACurrentMediaTime() - start) * 1000
                precondition(self.desk.reader.visibleAnchor!.progress > 0.95)
                self.jumpTimes.append(elapsed)
                self.round += 1
                if self.round < self.rounds {
                    self.desk.reader.jump(to: 0, flash: false)
                    self.later { self.find() }
                } else if self.name != "C02" {
                    self.desk.showFind(false)
                    self.inUpdate = true
                    self.later {
                        // Keep an unambiguous anchor just below a unique heading.
                        let middle = self.desk.outline[self.desk.outline.count / 2]
                        self.desk.reader.goToHeading(middle.block)
                        self.later { self.save() }
                    }
                } else {
                    self.finish()
                }
            }
        }
        private func save() {
            savedAnchor = desk.reader.visibleAnchor
            expected = "# Revision \(updateTimes.count)\n\n"
            let bytes = Data(expected.utf8) + original
            let atomic = updateTimes.count.isMultiple(of: 2)
            let url = file
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try bytes.write(to: url, options: atomic ? [.atomic] : [])
                    let end = CACurrentMediaTime()
                    DispatchQueue.main.async { self.updateStart = end }
                } catch { fatalError("Fixture write failed") }
            }
        }
        private func finish() {
            let info: [String: Any] = [
                "fixture": name, "textKit2": desk.reader.usesTextKit2, "findMs": searchTimes,
                "headingMs": jumpTimes, "refreshMs": updateTimes,
            ]
            print(
                "WORKFLOW " + String(decoding: try! JSONSerialization.data(withJSONObject: info), as: UTF8.self))
            fflush(stdout)
            desk.close(desk.active)
            try? FileManager.default.removeItem(at: folder)
            NSApp.terminate(nil)
        }
    }
#endif
