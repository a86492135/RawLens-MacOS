#!/bin/bash
set -euo pipefail
folder="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/.."
bash compile.sh
swiftc -swift-version 5 -target arm64-apple-macos13.0 -O -whole-module-optimization -module-cache-path .build/modules -import-objc-header Bridge.h Photos.swift Ratings.swift Tests/GridBenchmark.swift .build/libRawLens.a -lc++ -lz -framework Metal -framework CoreImage -o .build/grid-benchmark
.build/grid-benchmark "$folder"
