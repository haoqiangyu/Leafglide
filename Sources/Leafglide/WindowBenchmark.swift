#if LEAF_BENCH
    import AppKit
    import ReaderCore

    /// Exercise normal launch routing with a Launch Services file event.
    /// A separate, random archive is used exclusively by these two launches.
    final class WindowBenchmark {
        private let stage: String
        var reads = [URL]()
        private var renders = [URL]()
        init(_ stage: String) { self.stage = stage }

        private func file(_ index: Int) -> URL {
            Bundle.main.url(forResource: "loop-\(index)", withExtension: "md")!
        }
        private func require(_ condition: Bool, _ line: Int = #line) {
            guard !condition else { return }
            print(
                "WINDOWS FAILED", stage, line, NSApp.isActive, NSApp.keyWindow?.title ?? "-",
                NSApp.mainWindow?.title ?? "-", NSApp.orderedWindows.compactMap { ($0 as? ReaderWindow)?.title },
                reads.map(\.lastPathComponent), renders.map(\.lastPathComponent))
            fflush(stdout)
            exit(3)
        }
        private func session(_ first: Int) -> Session {
            let tabs = (first..<(first + 5)).map { Place(ref: Reference(file($0))) }
            return Session(places: tabs, active: 4, folder: nil, sidebar: true)
        }
        func start() {
            let saved = Library.shared.restoring
            if stage == "seed" {
                require(saved.isEmpty)
                _ = app.make(session(1))
                _ = app.make(session(6))
                app.desks[0].window?.makeKeyAndOrderFront(nil)
            } else {
                require(stage == "open" && saved.count == 2 && saved.allSatisfy { $0.places.count == 5 })
                require(saved[0].places[4].ref.url == file(5) && saved[1].places[4].ref.url == file(10))
                require(saved[1].places[1].anchor != nil)
                app.finishOpening()
            }
            NSApp.activate(ignoringOtherApps: true)
            Bench.shared.desk = app.current
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.require(false) }
        }
        func presented(_ desk: Desk) {
            guard let doc = desk.doc else {
                require(false)
                return
            }
            renders.append(doc.source.url)
            if renders.count == 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.check() }
            }
        }
        private func check() {
            require(reads.count == 2 && renders.count == 2 && app.desks.count == 2)
            require(app.desks.allSatisfy { $0.tabs.count == 5 && $0.tabs.filter { $0.lease != nil }.count == 1 })
            let front = app.desks[0]
            let second = app.desks[1]
            if stage == "seed" {
                require(front.active.url == file(5) && second.active.url == file(10))
                second.reader.goToHeading(second.doc!.headings[20].block)
                second.tabs[1].place?.anchor = second.reader.visibleAnchor
                front.reader.goToHeading(front.doc!.headings[11].block)
                front.window?.makeKeyAndOrderFront(nil)
                require(app.current === front)
                Library.shared.flush()
            } else {
                require(reads == [file(7), file(5)])
                require(front.active.url == file(5) && second.active.url == file(7))
                require(app.current === second)
                for (index, desk) in app.desks.enumerated() {
                    let doc = desk.doc!
                    let session = Library.shared.restoring[index]
                    let reference = session.places[index == 0 ? 4 : 1].anchor!
                    require(doc.restore(reference) == doc.restore(desk.reader.visibleAnchor))
                }
                app.open(file(7))
                require(app.current === second && reads.count == 2 && second.tabs.count == 5)
                checkFolderWindows()
                try! Library.shared.removeTemporarySession()
            }
            print(
                "WINDOWS", stage, app.desks.count, app.desks.flatMap(\.tabs).count,
                reads.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ","),
                renders.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ","))
            fflush(stdout)
            NSApp.terminate(nil)
        }

        private func checkFolderWindows() {
            func perform(_ command: String) {
                let items = NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items)
                let item = items.first { $0.representedObject as? String == command }!
                require(app.validateMenuItem(item))
                app.run(item)
            }
            let source = app.current!
            let original = source.active
            let count = app.desks.count
            let library = source.library
            let options = library.options
            defer { library.options = options }
            require(options.folderWindow == nil)
            let delegate: NSApplicationDelegate = app
            let dock = delegate.applicationDockMenu?(NSApp)!.items ?? []
            require(dock.map(\.title) == [L("新建窗口", "New window"), L("新建标签页", "New tab")])
            require(NSApp.sendAction(dock[0].action!, to: dock[0].target, from: nil))
            let dockWindow = app.desks.last!
            require(app.desks.count == count + 1 && dockWindow.tabs.count == 1)
            require(NSApp.sendAction(dock[1].action!, to: dock[1].target, from: nil))
            require(dockWindow.tabs.count == 2 && source.active === original)
            dockWindow.window?.close()
            perform("window")
            let peer = app.desks.last!
            require(app.desks.count == count + 1 && peer.tabs.count == 1 && peer.active.url == nil)
            perform("tab")
            require(peer.tabs.count == 2 && source.active === original)
            peer.closeTab(peer.active)
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            func showsFolder(_ desk: Desk) -> Bool {
                desk.folder.ref.map { Paths.same($0.url, folder) } == true
            }
            library.options.folderWindow = .current
            app.open(folder, in: peer)
            require(showsFolder(peer) && peer.files && app.desks.count == count + 1)
            require(peer.window?.title == folder.lastPathComponent)
            peer.window?.close()
            require(source.window?.title == original.name)
            app.open(folder, in: source)
            require(source.active === original && source.window?.title == folder.lastPathComponent)
            require(source.window?.representedURL == source.folder.ref?.url)
            source.closeFolder()
            require(source.window?.title == original.name && source.window?.representedURL == original.url)
            library.options.folderWindow = .new
            app.open(folder, in: source)
            let fresh = app.desks.last!
            require(fresh !== source && showsFolder(fresh) && fresh.active.url == nil)
            require(source.active === original && source.folder.ref == nil)
            library.options.folderWindow = nil
            let restored = Desk(fresh.session)
            require(showsFolder(restored) && app.desks.count == count + 1)
            restored.folder.close()
            fresh.window?.close()
            require(app.desks.count == count)
        }
    }
#endif
