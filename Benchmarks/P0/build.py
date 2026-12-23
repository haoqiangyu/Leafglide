"""Build isolated Release probes. Run at repository root after building Measure."""
from pathlib import Path
import subprocess
import sys
import shutil

BASE = 'a3d1c563f6863d60bbf21e42cfa421495cb45613'
HERE = Path(__file__).resolve().parent
CORE = Path('Sources/ReaderCore')


def instrument(path):
    # Keep timers out of shipped code. Abort on drift instead of losing a stage silently.
    s = path.read_text()
    def insert(key, before='', after=''):
        nonlocal s
        assert s.count(key) == 1, key
        s = s.replace(key, before + key + after)
    if path.name == 'DirectParagraphs.swift':
        insert('guard let parser =', 'let treeStart = tick(); ')
        insert('defer { cmark_node_free(root) }', after='; stage("tree", treeStart)')
        insert('protected = section', after='; let walkStart = tick(); defer { stage("walk", walkStart) }')
    else:
        insert('var p = try Protection(', 'let pre = tick(); ')
        insert('beforeMarkdown?()', after='; stage("protection", pre)')
        for node, inp in [('doc', 'p'), ('tree', 'section')]:
            insert(f'let {node} = Document(parsing: {inp}.text, options: [.disableSmartOpts])',
                   'let treeStart = tick(); ', '; stage("tree", treeStart)')
        insert('try builder.walk(doc)', 'let walkStart = tick(); ', '; stage("walk", walkStart)')
        insert('switch part.continuation {', 'let walkStart = tick(); defer { stage("walk", walkStart) }; ')
        insert('let snapshot = builder.result', 'let post = tick(); defer { stage("finish", post) }; ')
        if 'return try finish(direct)' in s:
            insert('return try finish(direct)', 'if serialTrial { phases["direct"] = 1 }; ')
    path.write_text(s)


def build(out, variant):
    dest = out / ('src-' + variant)
    dest.mkdir(parents=True)
    flags = []
    if variant in ('A', 'N'):
        flags = ['-DFROZEN_CORE']
        files = subprocess.check_output(['git', 'ls-tree', '-r', '--name-only', BASE, str(CORE)], text=True)
        for name in files.splitlines():
            if name.endswith('.swift'):
                (dest / Path(name).name).write_bytes(subprocess.check_output(['git', 'show', BASE + ':' + name]))
    else:
        for src in CORE.glob('*.swift'):
            shutil.copy(src, dest)
        if variant in ('B', 'D'):
            flags.append('-DLEAF_DIRECT_CMARK')
        if variant in ('B', 'R'):
            # New C backend, original inline traversal for unsupported documents.
            adapter = dest / 'MarkdownAdapter.swift'
            old = subprocess.check_output(['git', 'show', f'{BASE}:{CORE}/MarkdownAdapter.swift'], text=True)
            new = adapter.read_text()
            start, end = '    func inline(_ node: Markup)', '    private func anchor('
            inline = old[old.index(start):old.index(end)]
            if variant == 'R':
                # Hold dispatch fixed and reuse only the current text node's range.
                assert inline.count('let bytes = range(t)') == 1 and inline.count('t.range') == 2
                inline = inline.replace('t.range', 'location').replace(
                    'let bytes = range(t)', 'let location = t.range; let bytes = byteRange(location)')
            adapter.write_text(new[:new.index(start)] + inline + new[new.index(end):])
        instrument(dest / 'DirectParagraphs.swift')
    if variant != 'N':
        instrument(dest / 'MarkdownAdapter.swift')
    includes = ['swift-cmark/extensions', 'swift-cmark/src', 'swift-markdown/Sources/CAtomic', 'Yams/Sources/CYaml']
    objects = ['Markdown', 'cmark-gfm', 'cmark-gfm-extensions', 'CAtomic', 'CYaml', 'Yams']
    cmd = ['xcrun', '--sdk', 'macosx', 'swiftc', '-O', '-whole-module-optimization', '-module-name', 'ReaderCore',
           '-target', 'arm64-apple-macosx14.0', '-I', '.build/release', *flags]
    cmd += [f'-I.build/checkouts/{x}/include' for x in includes]
    cmd += [str(HERE / 'main.swift'), *map(str, sorted(dest.glob('*.swift')))]
    cmd += [f'.build/release/{x}.o' for x in objects]
    subprocess.run([*cmd, '-o', str(out / variant)], check=True)


if __name__ == '__main__':
    for variant in sys.argv[2:]:
        assert variant in ('A', 'B', 'C', 'D', 'N', 'R')
        build(Path(sys.argv[1]), variant)
