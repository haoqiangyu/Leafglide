#if LEAF_BENCH
    import AppKit
    import ReaderCore

    extension ReadingView {
        public func checkAXTree() -> [String: Any] {
            var seen = Set<ObjectIdentifier>()
            var path = [String]()
            let ax = page.documentElement
            func find(_ e: AnyObject, _ chain: [String]) -> Bool {
                guard chain.count < 30, seen.count < 10000, seen.insert(ObjectIdentifier(e)).inserted else {
                    return false
                }
                let names = chain + [String(describing: type(of: e))]
                if e === ax {
                    path = names
                    return true
                }
                let children: [Any]
                if let x = e as? NSView {
                    children = x.accessibilityChildren() ?? []
                } else if let x = e as? NSAccessibilityElement {
                    children = x.accessibilityChildren() ?? []
                } else if let x = e as? NSWindow {
                    children = x.accessibilityChildren() ?? []
                } else if let x = e as? NSAccessibilityProtocol {
                    children = x.accessibilityChildren() ?? []
                } else {
                    return false
                }
                for c in children { if find(c as AnyObject, names) { return true } }
                return false
            }
            guard let window else { return [:] }
            let found = find(window, [])
            let n = ax.accessibilityNumberOfCharacters()
            let range = NSRange(location: max(0, n - 9), length: min(9, n))
            let text = ax.accessibilityString(for: range)
            let visible = ax.accessibilityVisibleCharacterRange()
            let line = ax.accessibilityLine(for: range.location)
            let bound = ax.accessibilityRange(forLine: line)
            let rotors = ax.accessibilityCustomRotors().count
            let before = NSIntersectionRange(visible, range).length > 0
            ax.setAccessibilitySelectedTextRange(range)
            let selected = ax.accessibilitySelectedText() == text && ax.accessibilitySelectedTextRange() == range
            let endVisible = NSIntersectionRange(ax.accessibilityVisibleCharacterRange(), range).length > 0
            let bounds = ax.accessibilityFrame(for: range)
            ax.setAccessibilitySelectedTextRange(NSRange(location: 0, length: 0))
            let selectors = [
                "accessibilityStringForRange:", "accessibilityLineForIndex:", "accessibilityRangeForLine:",
                "accessibilityCustomRotors", "accessibilitySelectedTextRange",
                "setAccessibilitySelectedTextRange:",
                "accessibilityFrameForRange:", "accessibilityVisibleCharacterRange",
                "accessibilityNumberOfCharacters",
            ]
            let denied = selectors.filter { !ax.isAccessibilitySelectorAllowed(NSSelectorFromString($0)) }
            return [
                "path": path, "found": found, "denied": denied, "count": seen.count,
                "rotors": rotors, "characters": n, "source": model.source, "marker": text == "GLIDE-END",
                "lines": line + 1, "lineCorrect": NSLocationInRange(range.location, bound),
                "selected": selected, "before": before, "after": endVisible, "visibleFrame": !bounds.isEmpty,
                "returned": ax.accessibilityVisibleCharacterRange().location == 0,
                "focused": ax.isAccessibilityFocused(),
            ]
        }

        public func checkAccessibility(_ memory: () -> Double) -> [String: Any]? {
            guard let doc, !model.source, !model.pieces.isEmpty else { return nil }
            let ax = page.documentElement
            let top = viewport.minY
            let views = tiles.mapValues(ObjectIdentifier.init)
            let n = doc.body.length
            let initial = memory()
            let t = CACurrentMediaTime()
            let rotors = ax.accessibilityCustomRotors()
            let indexed = CACurrentMediaTime()
            let line = ax.accessibilityLine(for: n)
            let lines = CACurrentMediaTime()
            for i in 0..<10000 {
                let p = (i * 9973) % (n + 1)
                let number = ax.accessibilityLine(for: p)
                let range = ax.accessibilityRange(forLine: number)
                guard range.location <= p, p < NSMaxRange(range) || (p == n && NSMaxRange(range) == p) else {
                    return nil
                }
            }
            let done = CACurrentMediaTime()
            let after = memory()
            typealias Rotor = NSAccessibilityCustomRotor
            let parameters = Rotor.SearchParameters()
            var records = [[Double]]()
            var farthest: Rotor.ItemResult?
            var loader: (any NSAccessibilityElementLoading)?
            for rotor in rotors {
                guard let delegate = rotor.itemSearchDelegate else { return nil }
                parameters.currentItem = nil
                parameters.searchDirection = .previous
                parameters.filterString = ""
                guard let last = delegate.rotor(rotor, resultFor: parameters), let token = last.itemLoadingToken,
                    let elementLoader = rotor.itemLoadingDelegate,
                    elementLoader.accessibilityRangeInTargetElement?(withToken: token) == last.targetRange,
                    NSMaxRange(last.targetRange) <= n
                else { return nil }
                if farthest == nil || last.targetRange.location > farthest!.targetRange.location {
                    farthest = last
                    loader = elementLoader
                }
                parameters.searchDirection = .next
                let start = CACurrentMediaTime()
                var count = 0
                for _ in 0..<1000 {
                    let ok = autoreleasepool {
                        guard let next = delegate.rotor(rotor, resultFor: parameters),
                            let name = next.customLabel, !name.isEmpty
                        else { return false }
                        if let old = parameters.currentItem, next.targetRange.location < old.targetRange.location
                        {
                            return false
                        }
                        parameters.currentItem = next
                        return true
                    }
                    if !ok { break }
                    count += 1
                }
                let walked = CACurrentMediaTime()
                guard count > 0, count == 1000 || parameters.currentItem?.targetRange == last.targetRange else {
                    return nil
                }
                parameters.currentItem = nil
                parameters.filterString = "zzAbsentField"
                guard delegate.rotor(rotor, resultFor: parameters) == nil else { return nil }
                let miss = CACurrentMediaTime()
                records.append([
                    Double(count), (walked - start) * 1000, (miss - walked) * 1000,
                    Double(last.targetRange.location),
                ])
            }
            guard viewport.minY == top, tiles.mapValues(ObjectIdentifier.init) == views else { return nil }
            let filtered = memory()
            let begin = CACurrentMediaTime()
            if let farthest, let token = farthest.itemLoadingToken {
                guard loader?.accessibilityElement(withToken: token) === ax,
                    tiles[model.index(farthest.targetRange.location)] != nil
                else { return nil }
            }
            guard usesTextKit2 else { return nil }
            return [
                "initial": initial, "indexed": after, "filtered": filtered,
                "rotors": records, "indexMs": (indexed - t) * 1000, "lineMs": (lines - indexed) * 1000,
                "lines": line + 1,
                "lookupMs": (done - lines) * 1000, "jumpMs": (CACurrentMediaTime() - begin) * 1000, "length": n,
                "views": views.count,
            ]
        }
    }
#endif
