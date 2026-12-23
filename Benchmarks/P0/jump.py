"""Separate synchronous jump work from display and repeat after the window settles."""
import json
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(1, str(Path(__file__).resolve().parents[1]))
from foreground import require_foreground

root = Path(sys.argv[1]).resolve()
work = root/'appsrc'
out = root/'app-jump'
if sys.argv[2] == 'build':
    # Only the measurement copy can pass a boolean to the isolated parser.
    for path, before, after in [
            ('ReaderCore/ParserService.swift','proc.environment = [:]',
             'proc.environment = ["PROBE_SWIFT": ProcessInfo.processInfo.environment["PROBE_SWIFT"] == "1" ? "1" : "0"]'),
            ('ReaderCore/MarkdownAdapter.swift','static let useDirectParagraphs = true',
             'static let useDirectParagraphs = ProcessInfo.processInfo.environment["PROBE_SWIFT"] != "1"')]:
        source = Path('Sources')/path
        text = source.read_text()
        assert text.count(before) == 1
        (work/source).write_text(text.replace(before, after).replace('#if !LEAF_DIRECT_MIXED', '#if false'))
    path = Path('Sources/Leafglide/Benchmark.swift')
    src = path.read_text()
    src = src.replace('            let hits = Search.matches(in: doc.body, query: "GLIDE-END")', '''            let delay = Double(ProcessInfo.processInfo.environment["PROBE_WAIT"] ?? "0")!
            let perform = { [self] in
            let hits = Search.matches(in: doc.body, query: "GLIDE-END")''')
    src = src.replace('            let jumpStart =', '''            let tiles = reader.tileCount, runs = reader.runCount
            let built = reader.tileTime, detached = reader.detachTime
            let jumpStart =''')
    src = src.replace('reader.search(hits, index: 0, jump: true)', '''reader.search(hits, index: 0, jump: true)
            let afterWork = Date.timeIntervalSinceReferenceDate''')
    src = src.replace('"jumpMs": (afterJump - jumpStart) * 1000,','''"jumpMs": (afterJump - jumpStart) * 1000,
                "work": (afterWork - jumpStart) * 1000, "draw": (afterJump - afterWork) * 1000,
                "endToEnd": (afterJump - start) * 1000,
                "tiles": reader.tileCount - tiles, "runs": reader.runCount - runs,
                "build": (reader.tileTime - built) * 1000, "detach": (reader.detachTime - detached) * 1000,''')
    src = src.replace('        }\n        func capture(_ desk:', '''            }
            if delay == 0 { perform() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + delay / 1000, execute: perform) }
        }
        func capture(_ desk:''')
    assert 'if delay == 0' in src and 'let afterWork' in src
    (work/path).write_text(src)
    subprocess.run(['bash','Scripts/build.sh'], cwd=work, check=True,
                   env=dict(os.environ,LEAF_BENCH='1',LEAF_OUTPUT_DIR=str(out),SIGN_IDENTITY='-'))
else:
    require_foreground()
    app = out/'LeafglideBench.app/Contents/MacOS/Leafglide'
    mixed = sys.argv[2] == 'mixed'
    samples, rounds = ('C01,C03',25) if mixed else ('C03',15)
    for wait in (['0'] if mixed else ['0','220']):
        for version in 'ADDA':
            env = dict(os.environ, LEAF_FIXTURES=samples, LEAF_ROUNDS=str(rounds), PROBE_WAIT=wait,
                       PROBE_SWIFT='1' if version=='A' else '0')
            proc = subprocess.run([app], env=env, capture_output=True, text=True, timeout=80, check=True)
            rows = [json.loads(line[6:]) for line in proc.stdout.splitlines() if line.startswith('BENCH ')]
            assert len(rows) == len(samples.split(',')) * rounds
            rows = [r for r in rows if r['fixture']=='C03']
            assert len(rows)==rounds and all(r['parserPeakMiB']>0 and r['textKit2'] for r in rows)
            for r in rows:
                print(json.dumps(dict(wait=wait, version=version, **r)),flush=True)
