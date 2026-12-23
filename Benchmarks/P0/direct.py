"""Compare a frozen P0 source tree with the current direct cmark backend."""
from pathlib import Path
import sys
import subprocess
import shutil

HERE = Path(__file__).resolve().parent


def build(root, variant):
    src = root / 'p0/ReaderCore' if variant in ('old', 'swift') else Path('Sources/ReaderCore')
    dest = root / ('probe-' + variant)
    dest.mkdir(exist_ok=True)
    for source in src.glob('*.swift'):
        shutil.copy(source, dest)
    if variant == 'before-quote':
        path = 'Sources/ReaderCore/DirectParagraphs.swift'
        (dest / 'DirectParagraphs.swift').write_bytes(subprocess.check_output(['git', 'show', '903223d:'+path]))
    if variant in ('before-alert', 'before-nested'):
        for file in ('DirectParagraphs.swift', 'MarkdownAdapter.swift'):
            (dest / file).write_bytes(subprocess.check_output(['git', 'show', f'478b263:Sources/ReaderCore/{file}']))
        if variant == 'before-nested':
            # Reproduce the flat-list admission rule on the frozen intermediate source.
            path = dest / 'DirectParagraphs.swift'
            text = path.read_text()
            marker = '            for child in children(item) {'
            assert marker in text
            path.write_text(text.replace(marker, '            guard cmark_node_next(first) == nil else { return false }\n'+marker, 1))
    main = (HERE / 'main.swift').read_text()
    main = main.replace('case "core", "open", "check":', '''case "plan":
    let s = try FileReader.read(url)
    var p = try Protection(s)
    try p.compactLiterals(cancelled: { false })
    p.compactBlocks(s)
    let parts = try p.continuousBlocks() ?? p.sections() ?? []
    print(url.lastPathComponent, s.size, "edits", p.changes.count, "tokens", p.tokens.count,
          "restored", p.restoredCount, "decoded", p.decodedLines.count, "tables", p.plainRows.count,
          "sections", parts.count, parts.first.map { String(describing: $0.continuation) } ?? "-")
case "core", "open", "check":''')
    if variant == 'extras':
        for file in ('Experiments.swift', 'Incremental.swift'):
            shutil.copy(HERE / file, dest)
        main = main.replace('case "plan":', 'case "schedule": try scheduleTrial()\ncase "incremental": try incrementalTrial()\ncase "costs", "cache", "observe": try experiments(args[1], url: url, args: args)\ncase "plan":')
    (dest / 'main.swift').write_text(main)
    f = dest / 'MarkdownAdapter.swift'
    s = f.read_text().replace('return try finish(direct)', 'if serialTrial { phases["direct"] = 1 }; return try finish(direct)')
    s = s.replace('initialCount += added', 'if serialTrial { phases["sections", default: 0] += 1 }; initialCount += added')
    s = s.replace('let tree = Document(parsing: section.text', 'if serialTrial { phases["swiftSections", default: 0] += 1 }; let tree = Document(parsing: section.text')
    if variant == 'parallel':
        shutil.copy(HERE / 'Parallel.swift', dest)
        s = s.replace('            if let builder = try buildSections', """            if blockLimit == nil, let width = Int(ProcessInfo.processInfo.environment["SECTION_LANES"] ?? ""), width > 1,
                let merged = try parallelSections(parts, p, source, preserveBreaks, width, cancelled) {
                return try finish(merged)
            }
            if let builder = try buildSections""")
    if variant == 'pipeline':
        shutil.copy(HERE / 'Pipeline.swift', dest)
        t = dest / 'DirectParagraphs.swift'
        d = t.read_text().replace('initialCount: Int) throws', 'initialCount: Int, beforeWrite: (() -> Void)? = nil) throws')
        d = d.replace('        guard initialCount + count', '        beforeWrite?()\n        guard initialCount + count')
        t.write_text(d)
        s = s.replace('            if let builder = try buildSections', '            if blockLimit == nil, let merged = try pipeline(parts, p, source, preserveBreaks, cancelled) { return try finish(merged) }\n            if let builder = try buildSections')
    f.write_text(s)
    flags = ['-DLEAF_DIRECT_CMARK'] if variant in ('old', 'new') else []
    if variant in ('shipping', 'before-quote'):
        flags.append('-DLEAF_CHECK_REFRESH')
    if variant in ('new', 'parallel', 'pipeline', 'extras'):
        flags.append('-DLEAF_DIRECT_MIXED')
    includes = ['swift-cmark/extensions', 'swift-cmark/src', 'swift-markdown/Sources/CAtomic', 'Yams/Sources/CYaml']
    objects = ['Markdown', 'cmark-gfm', 'cmark-gfm-extensions', 'CAtomic', 'CYaml', 'Yams']
    cmd = ['xcrun', '--sdk', 'macosx', 'swiftc', '-O', '-whole-module-optimization', '-module-name', 'ReaderCore',
           '-target', 'arm64-apple-macosx14.0', '-I', '.build/release', *flags]
    cmd += [f'-I.build/checkouts/{x}/include' for x in includes]
    cmd += list(map(str, sorted(dest.glob('*.swift'))))
    cmd += [f'.build/release/{x}.o' for x in objects]
    subprocess.run([*cmd, '-o', str(root / variant)], check=True)


if __name__ == '__main__':
    for v in sys.argv[2:]:
        assert v in ('old', 'swift', 'new', 'shipping', 'before-quote', 'before-alert', 'before-nested', 'parallel', 'pipeline', 'extras')
        build(Path(sys.argv[1]), v)
