#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$(cd "$1" && pwd)"
dir="$out/appsrc"
variant=R
modes=0
for mode in "${LEAF_LIVE_TRIAL:-}" "${LEAF_MIXED_TRIAL:-}" "${LEAF_GATE_TRIAL:-}" "${LEAF_QUOTE_TRIAL:-}" "${LEAF_ROTOR_TRIAL:-}"; do
    if [[ -n "$mode" && "$mode" != 0 ]]; then modes=$((modes+1)); fi
done
if [[ "$modes" -gt 1 ]]; then
    echo "Select only one measurement variant per build" >&2
    exit 2
fi
if [[ "${LEAF_GATE_TRIAL:-}" == "1" ]]; then
    variant=G
    git archive 2507b88 Sources/ReaderCore Sources/Leafglide/{Desk,FolderMatches,LocalFileBenchmark,SearchBenchmark,RefreshBenchmark}.swift | tar -x -C "$dir"
else
    if [[ "${LEAF_MIXED_TRIAL:-}" == "1" ]]; then variant=D; fi
    cp Sources/ReaderCore/*.swift "$dir/Sources/ReaderCore/"
    cp Sources/Leafglide/{Desk,FolderMatches,RefreshBenchmark}.swift "$dir/Sources/Leafglide/"
    cp Sources/Leafglide/{LocalFileBenchmark,SearchBenchmark}.swift "$dir/Sources/Leafglide/"
fi
if [[ "${LEAF_QUOTE_TRIAL:-}" == before || "${LEAF_QUOTE_TRIAL:-}" == after ]]; then
    variant=Q
    if [[ "$LEAF_QUOTE_TRIAL" == before ]]; then
        variant=P
        git show 903223d:Sources/ReaderCore/DirectParagraphs.swift > "$dir/Sources/ReaderCore/DirectParagraphs.swift"
    fi
    cp "$out/tail-quote-after.md" "$dir/Fixtures/generated/SQuoted.md"
    cp "$out/tail-quote-reject.md" "$dir/Fixtures/generated/SRejected.md"
    python3 - "$out/tail-quote-many.md" "$dir/Fixtures/generated/SQuoteList.md" <<'PYTHON'
from pathlib import Path
import sys
Path(sys.argv[2]).write_bytes(Path(sys.argv[1]).read_bytes() * 9 + b"\n\n## End\n\nGLIDE-END")
PYTHON
fi
if [[ "${LEAF_ROTOR_TRIAL:-}" == 1 ]]; then
    variant=T
fi
if [[ "${LEAF_LIVE_TRIAL:-}" == 1 || "${LEAF_LIVE_TRIAL:-}" == paint ]]; then
    variant=L
    if [[ "$LEAF_LIVE_TRIAL" == paint ]]; then variant=F; fi
    python3 -B Benchmarks/P0/live_probe.py "$dir"
else
    cp Sources/ReaderRendering/{Tile,RunView}.swift "$dir/Sources/ReaderRendering/"
    cp Sources/Leafglide/ScrollBenchmark.swift "$dir/Sources/Leafglide/"
    if [[ "$variant" == T ]]; then
        cp Sources/ReaderRendering/ReadingView.swift "$dir/Sources/ReaderRendering/"
    else
        git show 151f9de:Sources/ReaderRendering/ReadingView.swift > "$dir/Sources/ReaderRendering/ReadingView.swift"
    fi
fi
cd "$dir"
python3 - <<'PY'
from pathlib import Path
import os
if os.getenv('LEAF_MIXED_TRIAL') == '1':
    p=Path('Sources/ReaderCore/MarkdownAdapter.swift')
    s=p.read_text()
    assert '#if !LEAF_DIRECT_MIXED' in s
    p.write_text(s.replace('#if !LEAF_DIRECT_MIXED', '#if false'))
p=Path('Sources/Leafglide/LocalFileBenchmark.swift')
s=p.read_text().replace('later(stress == nil ? 1.0 : (stress == "S07" ? 1.5 : 0.5))', '''later(Double(ProcessInfo.processInfo.environment["LEAF_SCROLL_WAIT"] ?? "220")! / 1000)''')
assert 'LEAF_SCROLL_WAIT' in s
p.write_text(s)
p=Path('Sources/ReaderCore/FileAccess.swift')
s=p.read_text().replace('if replacement { fire = now + 0.11 }','''if replacement {
            let delay = Double(ProcessInfo.processInfo.environment["LEAF_REPLACE_MS"] ?? "110") ?? 110
            fire = now + delay / 1000
        }''')
assert 'LEAF_REPLACE_MS' in s
p.write_text(s)
p=Path('Sources/Leafglide/Desk.swift')
s=p.read_text().replace('private var pendingSearch: WorkLane.Delayed?', 'var pendingSearch: WorkLane.Delayed?')
s=s.replace('let refreshing = old != nil', 'let refreshing = ProcessInfo.processInfo.environment["LEAF_RUN_REFRESH"] != "0" && old != nil')
assert 'LEAF_RUN_REFRESH' in s or os.getenv('LEAF_GATE_TRIAL') == '1'
p.write_text(s)
p=Path('Sources/Leafglide/SearchBenchmark.swift')
p.write_text(p.read_text().replace('                    type(term)\n','''                    type(term)
                    if ProcessInfo.processInfo.environment["LEAF_SUBMIT"] == "1" {
                        desk.pendingSearch?.submitNow()
                        desk.pendingSearch?.submitNow()
                    }
'''))
PY
LEAF_BENCH=1 LEAF_OUTPUT_DIR="$out/app-$variant" SIGN_IDENTITY=- bash Scripts/build.sh
