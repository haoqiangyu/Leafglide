#if LEAF_BENCH
    import AppKit
    import ReaderCore

    /// Dispatch the command from the synchronous parser boundary on the worker.
    /// Measure queueing, presentation, worker exit and the next frame separately.
    final class ResponsivenessBenchmark {
        let desk: Desk
        let large, small: URL
        let count: Int
        let rejected: Bool
        var index = 0
        var command = ""
        var began = 0.0
        var row = [String: Double]()
        var finishing = false
        init(_ desk: Desk, name: String, count: Int) {
            precondition(
                ["C03", "C04", "C06", "C07", "C15-B", "S02", "S03", "S04", "S09", "S15", "S18"].contains(name)
            )
            self.desk = desk
            large = Bundle.main.url(forResource: name, withExtension: "md")!
            small = Bundle.main.url(forResource: "C01", withExtension: "md")!
            self.count = count
            rejected = name == "C15-B"
        }
        func start() {
            MarkdownAdapter.willParse = { [weak self] url in
                let requested = CACurrentMediaTime()
                DispatchQueue.main.async {
                    if let self, self.large == url {
                        precondition(!self.rejected)
                        self.issue(requested)
                    }
                }
            }
            next()
        }
        private func next() {
            let commands = rejected ? ["switch"] : ["cancel", "close", "switch", "menu"]
            guard index < count * commands.count else {
                NSApp.terminate(nil)
                return
            }
            precondition(desk.tabs.count == 1 && desk.active.url == nil)
            command = commands[index % commands.count]
            row = [:]
            finishing = false
            desk.open(Reference(large))
            if rejected { waitForRejection() }
        }
        private func waitForRejection() {
            if desk.parseJob != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.005, execute: waitForRejection)
                return
            }
            precondition(desk.doc == nil && desk.error == desk.reason(Failure.complexity))
            issue(CACurrentMediaTime())
        }
        private func present() {
            desk.window?.displayIfNeeded()
            CATransaction.flush()
        }
        private func issue(_ requested: Double) {
            precondition(desk.active.url == large && desk.doc == nil)
            began = requested
            row["queueMs"] = (CACurrentMediaTime() - requested) * 1000
            switch command {
            case "cancel": desk.cancel()
            case "close": desk.close(desk.active)
            case "switch": desk.open(Reference(small))
            default:
                let before = desk.sidebar
                let item = NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items).first {
                    $0.representedObject as? String == "side"
                }!
                precondition(NSApp.sendAction(item.action!, to: item.target, from: item))
                precondition(before != desk.sidebar)
                desk.cancel()
            }
            DispatchQueue.main.async {
                self.present()
                self.row["responseMs"] = (CACurrentMediaTime() - requested) * 1000
                self.check()
            }
        }
        func stopped(_ url: URL, at time: Double) {
            guard url == large && !rejected else { return }
            precondition(time >= began)
            row["workerMs"] = (time - began) * 1000
            check()
        }
        func ready() {
            precondition(command == "switch" && desk.doc?.source.url == small && desk.doc?.headings.count == 38)
            present()
            row["smallMs"] = (CACurrentMediaTime() - began) * 1000
            check()
        }
        private func check() {
            guard !finishing, row["responseMs"] != nil, rejected || row["workerMs"] != nil,
                command != "switch" || row["smallMs"] != nil
            else { return }
            finishing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
                precondition(self.desk.doc?.source.url == (self.command == "switch" ? self.small : nil))
                let result = String(
                    decoding: try! JSONSerialization.data(withJSONObject: self.row), as: UTF8.self)
                print("RESPONSE", self.command, result)
                fflush(stdout)
                // Closing the inactive tab first prevents a new large parse.
                for tab in self.desk.tabs where tab !== self.desk.active { self.desk.close(tab) }
                if self.desk.active.url != nil { self.desk.close(self.desk.active) }
                self.index += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: self.next)
            }
        }
    }
#endif
