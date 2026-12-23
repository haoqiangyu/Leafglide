#!/bin/bash
# Isolated source tree and ad hoc signed measurement bundles, never dist/.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
out="$(cd "$1" && pwd)"
dir="$out/appsrc"
mkdir "$dir"
git archive a3d1c563f6863d60bbf21e42cfa421495cb45613 | tar -x -C "$dir"
mkdir "$dir/.build"
cp -R .build/{checkouts,repositories,workspace-state.json,AppIcon.icns} "$dir/.build/"
test -f "$root/node_modules/mermaid/dist/mermaid.min.js"
ln -s "$root/node_modules" "$dir/node_modules"
cd "$dir"
python3 -B Fixtures/generate.py
python3 - <<'PY'
from pathlib import Path
p = Path('Sources/Leafglide/Benchmark.swift')
s = p.read_text().replace('desk.open(Reference(url))', 'PipelineClock.begin(); desk.open(Reference(url))')
s = s.replace('let now = Date.timeIntervalSinceReferenceDate', '''let now = Date.timeIntervalSinceReferenceDate
            PipelineClock.mark("window")
            let stages = PipelineClock.end()
            precondition(reader.visibleAnchor != nil && doc.source.url.lastPathComponent == names[index % names.count] + ".md")''')
s = s.replace('"iteration": index,', '"stages": stages, "iteration": index,')
assert s.count('PipelineClock.begin()') == 1 and s.count('PipelineClock.end()') == 1
p.write_text(s)
PY
for v in A C D; do
    if [[ "$v" == C ]]; then
        cp "$root/Package.swift" .
        cp "$root"/Sources/ReaderCore/{MarkdownAdapter,DirectParagraphs,FolderTextSearch}.swift Sources/ReaderCore/
    elif [[ "$v" == D ]]; then
        sed -i '' 's/#if LEAF_DIRECT_CMARK/#if true/' Sources/ReaderCore/MarkdownAdapter.swift
    fi
    LEAF_BENCH=1 LEAF_OUTPUT_DIR="$out/app-$v" SIGN_IDENTITY=- bash Scripts/build.sh
done
