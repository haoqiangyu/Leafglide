#if LEAF_BENCH
    import AppKit
    extension ReadingView {
        // Empty source rows have a gutter label but no glyph rectangle.
        public func sourceLineVisible(_ index: Int) -> Bool {
            guard model.source, let doc, doc.source.lineOffsets.indices.contains(index),
                let tile = tiles[model.index(doc.source.lineOffsets[index])],
                tile.piece.row == index, tile.piece.first,
                let label = tile.subviews.compactMap({ $0 as? ReadingLabel }).first(where: {
                    $0.text == String(index + 1)
                })
            else { return false }
            return !label.visibleRect.isEmpty && viewport.contains(label.convert(label.bounds, to: page))
        }
        public func pressNoteForCheck(_ position: Int) -> Bool {
            guard pointVisible(position), let tile = tiles[model.index(position)],
                let text = tile.texts.first(where: { NSLocationInRange(position, $0.range) })
            else { return false }
            let rect = text.rect(at: position)
            text.activate(at: NSPoint(x: rect.midX, y: rect.midY))
            return true
        }
        public var visiblePiecesMounted: Bool {
            guard doc != nil, !model.pieces.isEmpty else { return false }
            return (model.at(viewport.minY + 1)...model.at(viewport.maxY - 1)).allSatisfy {
                tiles[$0]?.window != nil
            }
        }
        public func pointVisible(_ position: Int) -> Bool {
            let index = model.index(position)
            if let mark = tiles[index]?.mediaHighlight, mark.current {
                return !mark.visibleRect.isEmpty && mark.convert(mark.bounds, to: page).intersects(viewport)
            }
            guard let tile = tiles[index],
                let text = tile.texts.first(where: { NSLocationInRange(position, $0.range) })
            else { return false }
            let rect = text.rect(at: position)
            return rect.intersects(text.visibleRect) && text.convert(rect, to: page).intersects(viewport)
        }
        public func selectForContinuity(_ range: NSRange) {
            selectForReflow(range)
            changedSelection()
        }
        public func selectForReflow(_ target: NSRange) {
            base = target.location
            focus = NSMaxRange(target)
            cell = tiles[model.index(base)]?.texts.first(where: { NSLocationInRange(base, $0.range) })?.cellRange(
                at: base)
            for tile in tiles.values { tile.updateSelection() }
        }

        public func reflowHit(_ target: NSRange) -> Bool {
            guard let tile = tiles[model.index(target.location)],
                let text = tile.texts.first(where: { NSLocationInRange(target.location, $0.range) })
            else { return false }
            let rect = text.convert(text.rect(at: target.location), to: page)
            let (location, run) = hit(NSPoint(x: rect.midX, y: rect.midY))
            return run === text && (cell == nil || run?.cellRange(at: location) == cell)
        }

        public func rowMetrics(at position: Int) -> [Double] {
            guard let tile = tiles[model.index(position)] else { return [] }
            return [Double(tile.texts.count), tile.frame.height, tile.frame.minY - viewport.minY]
        }
        public func sweep(to fraction: Double) -> [Double] {
            let rows = tiles.values.compactMap(\.slide)
            guard let first = rows.first, let document = first.documentView else { return [] }
            let width = document.frame.width - first.bounds.width
            let x = (width * fraction).rounded()
            first.scroll(to: NSPoint(x: x, y: 0))
            let count = Set(rows.map(ObjectIdentifier.init)).count
            let error = rows.map { abs($0.bounds.minX - x) }.max() ?? 0
            return [Double(count), Double(rows.count), width, error]
        }
    }
#endif
