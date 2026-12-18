#if LEAF_BENCH
    import AppKit

    extension ReadingView {
        public func pressTask(_ glyph: String) -> Bool {
            let range = model.text.range(of: glyph)
            guard range.location != NSNotFound, let window else { return false }
            jump(to: range.location, flash: false)
            window.displayIfNeeded()
            guard pointVisible(range.location), let tile = tiles[model.index(range.location)],
                let run = tile.texts.first(where: { NSLocationInRange(range.location, $0.range) })
            else { return false }
            let r = run.rect(at: range.location)
            let p = run.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
            guard window.contentView?.hitTest(p) === run else { return false }
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: true)
            run.mouseDown(with: event(.leftMouseDown))
            return window.firstResponder === page && model.text.substring(with: range) == glyph
        }

        public func selectForCopy() -> Bool {
            takeFocus()
            guard window?.firstResponder === page,
                page.tryToPerform(NSSelectorFromString("selectAll:"), with: nil)
            else {
                return false
            }
            return selection.location == 0 && selection.length == model.text.length && selection.length > 0
        }

        public func requestCopy() -> Bool {
            window?.firstResponder === page && page.tryToPerform(NSSelectorFromString("copy:"), with: nil)
        }

        public func rejectEdits() -> Bool {
            guard let window, window.firstResponder === page else { return false }
            let original = selection
            for (code, key) in [(51, "\u{7f}"), (117, "\u{f728}"), (7, "x")] {
                guard
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key,
                        isARepeat: false, keyCode: UInt16(code))
                else { return false }
                page.keyDown(with: event)
            }
            for name in ["cut:", "paste:", "delete:", "deleteBackward:", "deleteForward:", "saveDocument:"] {
                if page.tryToPerform(NSSelectorFromString(name), with: nil) { return false }
            }
            return selection == original && window.firstResponder === page
                && tiles.values.flatMap(\.texts).allSatisfy { !$0.isEditable && !$0.allowsUndo }
        }
    }
#endif
