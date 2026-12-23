#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset PYTHONOPTIMIZE LEAF_ALLOW_FOREGROUND
python3 -B Benchmarks/check_background.py
python3 -B Scripts/localizations.py
nice -n 15 python3 Fixtures/generate.py
cmp Fixtures/manifest.json Fixtures/generated/manifest.json
nice -n 15 python3 Fixtures/stress.py
cmp Fixtures/stress.json Fixtures/generated/stress.json
nice -n 15 python3 Fixtures/search.py
cmp Fixtures/search.json Fixtures/generated/search.json
# Ask SwiftPM to enumerate every case explicitly. On macOS 27 the automatic
# XCTest bundle scan can initialize Contacts even for a minimal QuickLookUI test.
# Keep stderr intact so service errors from actual test execution stay visible.
nice -n 15 swift test -c release --jobs 2 --disable-automatic-resolution --filter '.*'
