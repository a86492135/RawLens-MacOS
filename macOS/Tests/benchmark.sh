#!/bin/bash
set -euo pipefail
if [[ $# -lt 1 || ! -d "$1" ]]; then
    echo "Usage: bash macOS/Tests/benchmark.sh /path/to/photos [--scrub | --reverse] [--reopen]" >&2
    exit 1
fi
source_folder="$(cd "$1" && pwd -P)"
shift
cd "$(dirname "$0")/.."
bash compile.sh
cat Detail.h Develop.metal > .build/Develop.metal
swiftc -swift-version 5 -target arm64-apple-macos13.0 -O -whole-module-optimization -module-cache-path .build/modules -import-objc-header Bridge.h Photos.swift Ratings.swift Viewer.swift CardCopy.swift Session.swift Tests/FolderBenchmark.swift .build/libRawLens.a -lc++ -lz -framework Metal -framework CoreImage -o .build/benchmark
.build/benchmark "$source_folder" "$@"
