#if LEAF_BENCH
    import AppKit
    import CryptoKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct ReadOnlyBenchmark {
        let desk: Desk
        struct Failure: Error { let stage: String }

        func run(_ mode: String) async {
            do {
                let driver = ModeBenchmark(desk: desk)
                try await driver.wait { app.incoming.count == 1 }
                let url = app.incoming.removeFirst()
                guard url.isFileURL, url.lastPathComponent.hasPrefix("leaf-check-") else {
                    throw Failure(stage: "input")
                }
                desk.open(Reference(url))
                try await driver.wait { desk.doc != nil && !desk.loading }
                var row = try await exercise(mode)
                desk.close(desk.active)
                try await driver.wait { desk.doc == nil && !desk.copying }
                try await Task.sleep(nanoseconds: 1_000_000_000)
                row["closed"] = Bench.memory()
                row["peak"] = Bench.memory(peak: true)
                print(
                    "READONLY " + String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self)
                )
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("CHECK FAILED", (error as? Failure)?.stage ?? "timeout")
                fflush(stdout)
                exit(7)
            }
        }

        private func exercise(_ mode: String) async throws -> [String: Any] {
            guard let doc = desk.doc else { throw Failure(stage: "document") }
            let driver = ModeBenchmark(desk: desk)
            let board = Transfer.shared.pasteboard
            defer { board.releaseGlobally() }
            let actions = mode == "actions"
            var row = [String: Any]()
            row["bytes"] = doc.source.size
            row["first"] = Bench.memory()
            row["parser"] = Bench.shared.workerPeak
            if actions {
                for task in ["☐", "☑"] {
                    guard desk.reader.pressTask(task) else { throw Failure(stage: "task") }
                }
                desk.showFind(true)
                desk.query = "LEAF-READ-ONLY"
                try await driver.wait { !desk.searching && !desk.hits.isEmpty }
                row["hits"] = desk.hits.count
                desk.next(-1)
                guard let hit = desk.hits.last, desk.reader.pointVisible(hit.location) else {
                    throw Failure(stage: "search")
                }
                desk.showFind(false)
                row["tasks"] = 2
            }
            let modes = actions ? ["body", "source", "original"] : [mode]
            for kind in modes {
                if (kind == "source") != desk.source { desk.toggleMode() }
                try await driver.wait { desk.reader.coordinates != nil }
                if kind != "original" {
                    guard desk.reader.selectForCopy() else { throw Failure(stage: "focus-" + kind) }
                    if actions && !desk.reader.rejectEdits() { throw Failure(stage: "edit-" + kind) }
                }
                let prefix = kind + "-"
                let stamp = board.changeCount
                row[prefix + "before"] = Bench.memory()
                row[prefix + "priorPeak"] = Bench.memory(peak: true)
                let start = CACurrentMediaTime()
                if kind == "original" {
                    desk.copy(doc.source.text)
                } else if !desk.reader.requestCopy() {
                    throw Failure(stage: "copy")
                }
                row[prefix + "dispatchMs"] = (CACurrentMediaTime() - start) * 1000
                row[prefix + "async"] = desk.copying
                try await driver.wait { !desk.copying }
                row[prefix + "elapsedMs"] = (CACurrentMediaTime() - start) * 1000
                row[prefix + "peak"] = Bench.memory(peak: true)
                row[prefix + "after"] = Bench.memory()
                if row[prefix + "async"] as? Bool == true {
                    for (key, value) in Transfer.shared.metrics { row[prefix + key] = value }
                }
                try autoreleasepool {
                    guard board.changeCount != stamp, let bytes = board.data(forType: .string),
                        desk.doc?.revision == doc.revision, desk.reader.usesTextKit2
                    else { throw Failure(stage: "pasteboard") }
                    row[prefix + "size"] = bytes.count
                    row[prefix + "digest"] = Data(SHA256.hash(data: bytes)).base64EncodedString()
                    if actions {
                        let expected = kind == "body" ? doc.copy() : doc.source.text
                        guard bytes.elementsEqual(expected.utf8) else { throw Failure(stage: "bytes-" + kind) }
                    }
                }
            }
            if actions {
                let count = desk.readCount
                desk.load(manual: true)
                try await driver.wait {
                    desk.parseJob == nil && !desk.loading && desk.doc?.revision != doc.revision
                }
                guard desk.readCount > count, desk.error.isEmpty, desk.doc?.source.digest == doc.source.digest
                else {
                    throw Failure(stage: "reload")
                }
                row["reloaded"] = true
            }
            return row
        }
    }
#endif
