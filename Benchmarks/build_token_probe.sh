#!/bin/bash
# Build only a command line executable. ReaderCore sources may come from a baseline checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
core="${2:-Sources/ReaderCore}"
bin="$(swift build -c release --show-bin-path)"
checkout=".build/checkouts"
options=()
if [[ "${4:-}" == "packet-baseline" ]]; then options+=(-DPACKET_BASELINE); fi
if [[ "${4:-}" == "ax-baseline" ]]; then options+=(-DAX_BASELINE); fi
if [[ "${4:-}" == "read-baseline" ]]; then options+=(-DREAD_BASELINE); fi
if [[ "${4:-}" == "copy-baseline" ]]; then options+=(-DCOPY_BASELINE); fi
if [[ "${4:-}" == "heading-baseline" ]]; then options+=(-DHEADING_BASELINE); fi
if [[ "${4:-}" == "line-baseline" ]]; then options+=(-DLINE_BASELINE); fi
swiftc ${options[@]+"${options[@]}"} -sdk "$(xcrun --sdk macosx --show-sdk-path)" -O -whole-module-optimization -module-name ReaderCore -target "$(uname -m)-apple-macosx14.0" \
    -I "$bin" -I "$checkout"/swift-cmark/src/include -I "$checkout"/swift-cmark/extensions/include \
    -I "$checkout"/Yams/Sources/CYaml/include -I "$checkout"/swift-markdown/Sources/CAtomic/include \
    "$core"/*.swift "${3:-Benchmarks/TokenProbe.swift}" \
    "$bin"/{Markdown,CAtomic,cmark-gfm,cmark-gfm-extensions,Yams,CYaml}.o -o "$1"
