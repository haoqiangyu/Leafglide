"""Add cold-start display counters in the isolated measurement tree only."""
from pathlib import Path
import os
import subprocess
import sys

repo = Path(__file__).resolve().parents[2]
work = Path(sys.argv[1]).resolve()
assert (work / 'Sources').resolve() != (repo / 'Sources').resolve()
assert work.name == 'appsrc' and not (work / '.git').exists()


def patch(source, *edits):
    path = work / 'Sources' / source
    # Freeze the pre-VoiceOver rendering sources used for L and F.
    original = subprocess.check_output(['git', 'show', '151f9de:Sources/' + source], cwd=repo)
    path.write_bytes(original)
    edit(path, *edits)


def edit(path, *edits):
    text = path.read_text()
    for old, new in edits:
        assert text.count(old) == 1, (path, old)
        text = text.replace(old, new)
    path.write_text(text)


patch('ReaderRendering/ReadingView.swift',
      ('public var glyphDraws = 0', '''public var glyphDraws = 0
        public var replaceMs = 0.0, measureWidthMs = 0.0
        public var scrollFontSize: Double { Double(style.size) }'''))
patch('ReaderRendering/Tile.swift',
      ('let text = reader.model.text.substring(with: piece.range)\n                let attributes',
       '''let widthStart = CACurrentMediaTime()
                let text = reader.model.text.substring(with: piece.range)
                let attributes'''),
      ('width = max(w, ceil(longest) + inset + right + 6)',
       '''width = max(w, ceil(longest) + inset + right + 6)
                reader.measureWidthMs += (CACurrentMediaTime() - widthStart) * 1000'''))
patch('ReaderRendering/RunView.swift',
      ('            textStorage?.setAttributedString(s)', '''            let storeStart = CACurrentMediaTime()
            textStorage?.setAttributedString(s)
            reader.replaceMs += (CACurrentMediaTime() - storeStart) * 1000'''),
      ('        textStorage?.setAttributedString(content)', '''        let storeStart = CACurrentMediaTime()
        textStorage?.setAttributedString(content)
        reader?.replaceMs += (CACurrentMediaTime() - storeStart) * 1000'''))
patch('Leafglide/ScrollBenchmark.swift',
      ('var warmup = 12', '''var warmup = 0
        var requestedAt = 0.0, initialCallbackMs = 0.0'''),
      ('link.add(to: .main, forMode: .common)', '''requestedAt = CACurrentMediaTime()
            previous = requestedAt
            link.add(to: .main, forMode: .common)'''),
      ('if first == nil { first = link.targetTimestamp }', '''if first == nil {
                first = link.timestamp
                initialCallbackMs = (now - requestedAt) * 1000
            }'''),
      ('let text = view.reusedText, rowsReused = view.reusedRows', '''let text = view.reusedText, rowsReused = view.reusedRows
            let runs = view.runCount, prepared = view.headerCount, used = view.headerUses
            let headers = view.headerMs, replace = view.replaceMs, width = view.measureWidthMs'''),
      ('Double(view.bandCount), Double(view.rowCount),', '''Double(view.bandCount), Double(view.rowCount),
                Double(view.runCount - runs), Double(view.headerCount - prepared), Double(view.headerUses - used),
                view.headerMs - headers, view.replaceMs - replace, view.measureWidthMs - width,'''),
      ('"reusedRows", "glyphDraws", "runs", "bands", "rows",', '''"reusedRows", "glyphDraws", "runs", "bands", "rows",
                        "mountedRuns", "preparedHeaders", "usedHeaders", "headerMs", "replaceMs", "codeWidthMs",'''),
      ('"fixture": name, "requestedHz": rate,', '''"warmup": 0, "initialCallbackMs": initialCallbackMs,
                    "screenWidth": desk.window?.screen?.frame.width ?? 0,
                    "screenHeight": desk.window?.screen?.frame.height ?? 0,
                    "fontSize": view.scrollFontSize, "dark": desk.window?.effectiveAppearance.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua,
                    "fixture": name, "requestedHz": rate,'''))

# Enumerating the layer tree adds work between callbacks. Keep this diagnostic
# separate from the primary traces. Dirty areas can overlap across views.
if os.getenv('LEAF_LIVE_TRIAL') == 'paint':
    sources = work / 'Sources'
    edit(sources / 'ReaderRendering/ReadingView.swift',
         ('public var glyphDraws = 0', '''public var glyphDraws = 0
        public var pageArea = 0.0, glyphArea = 0.0'''),
         ('owner?.presented()', '''owner?.pageArea += dirtyRect.width * dirtyRect.height
        owner?.presented()'''))
    edit(sources / 'ReaderRendering/RunView.swift',
         ('reader?.glyphDraws += 1', '''reader?.glyphDraws += 1
            reader?.glyphArea += dirtyRect.width * dirtyRect.height'''))
    edit(sources / 'Leafglide/ScrollBenchmark.swift',
         ('var warmup = 0', '''var warmup = 0
        private var previousLayers: Set<ObjectIdentifier>?
        private func layers() -> Set<ObjectIdentifier> {
            var ids = Set<ObjectIdentifier>()
            func visit(_ layer: CALayer) {
                ids.insert(ObjectIdentifier(layer))
                layer.sublayers?.forEach(visit)
            }
            if let root = desk.window?.contentView?.layer { visit(root) }
            else if let root = desk.reader.scrollView.layer { visit(root) }
            return ids
        }'''),
         ('requestedAt = CACurrentMediaTime()', '''previousLayers = layers()
            requestedAt = CACurrentMediaTime()'''),
         ('let runs = view.runCount', '''let page = view.pageArea, glyph = view.glyphArea
            let runs = view.runCount'''),
         ('stages.append([', '''let current = layers()
            let changed = current.symmetricDifference(previousLayers ?? []).count
            previousLayers = current
            stages.append(['''),
         ('view.measureWidthMs - width,', '''view.measureWidthMs - width,
                view.pageArea - page, view.glyphArea - glyph, Double(current.count), Double(changed),'''),
         ('"codeWidthMs",', '''"codeWidthMs", "pageArea", "glyphArea", "layers", "changedLayers",'''))
