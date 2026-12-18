#if LEAF_BENCH
    import AppKit
    import ReaderRendering

    extension MediaBenchmark {
        @MainActor func steady() async throws {
            let start = CACurrentMediaTime()
            func stage(_ name: String) {
                let state = desk.reader.mediaState
                print(
                    "STAGE", name, CACurrentMediaTime() - start, Bench.memory(), state.graphs, state.formulas,
                    Double(clock()) / Double(CLOCKS_PER_SEC))
                fflush(stdout)
            }
            MediaProbe.coreOnly = true
            desk.active.place?.anchor = nil
            desk.commit(full)
            desk.window?.displayIfNeeded()
            CATransaction.flush()
            stage("core")
            try await Task.sleep(nanoseconds: 30_000_000_000)
            stage("core30")
            MediaProbe.coreOnly = false
            MediaProbe.begin()
            desk.reader.show(full, source: false, style: desk.library.style, anchor: nil, restore: true)
            while MediaProbe.isBusy || desk.reader.mediaState.pending > 0 {
                try await Task.sleep(nanoseconds: 2_000_000)
                precondition(CACurrentMediaTime() - start < 45)
            }
            desk.window?.displayIfNeeded()
            CATransaction.flush()
            precondition(desk.reader.mediaState.graphs >= 2)
            stage("ready")
            try await Task.sleep(nanoseconds: 31_000_000_000)
            stage("idle")
            try await Task.sleep(nanoseconds: 62_000_000_000)
            stage("idle60")
            print(
                "MEDIA "
                    + String(decoding: try JSONSerialization.data(withJSONObject: MediaProbe.jobs), as: UTF8.self)
            )
            desk.close(desk.active)
            stage("closed")
            try await Task.sleep(nanoseconds: 30_000_000_000)
            stage("closed30")
            try await Task.sleep(nanoseconds: 30_000_000_000)
            stage("closed60")
            NSApp.terminate(nil)
        }
    }
#endif
