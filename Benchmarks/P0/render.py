"""Build an isolated CodeLexer and AppKit text measurement experiment."""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
work = root/'render'
work.mkdir(exist_ok=True)
script = Path(__file__).resolve().parent
src = Path('Sources/ReaderRendering/CodeLexer.swift').read_text()
needle = '            let name = String(decoding: text[start..<i], as: UTF16.self)'
assert src.count(needle) == 1
src = src.replace(needle, '''            if grouped, text[start..<i].allSatisfy({ $0 < 128 }) {
                let match = language.lookup(text[start..<i])
                if script { expectsValue = match.1 }
                return match.0
            }
''' + needle)
src = src.replace('struct CodeLexer {', 'struct CodeLexer {\n    var grouped = false')
(work/'main.swift').write_text(src + '\n' + (script/'Render.swift').read_text())
subprocess.run(['xcrun', 'swiftc', '-O', work/'main.swift', '-o',work/'trial'], check=True)
