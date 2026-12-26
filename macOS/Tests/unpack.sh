#!/bin/bash
set -euo pipefail
if [ "$#" -eq 0 ]; then
    echo "Usage: bash macOS/Tests/unpack.sh /path/to/photos/*.ARW" >&2
    exit 2
fi
mac="$(cd "$(dirname "$0")/.." && pwd -P)"
(
    cd "$mac"
    bash compile.sh
    clang++ -std=c++17 -O3 -DUSE_JPEG -DUSE_ZLIB -DUSE_X3FTOOLS -DRAWLENS_MAC_DECODERS \
        -I../third_party/LibRaw-202611 Tests/UnpackBenchmark.cpp .build/libraw/libraw.a -lz -o .build/unpack-time
)
exec "$mac/.build/unpack-time" "$@"
