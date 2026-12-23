#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
clang++ -std=c++17 -O2 -DUSE_JPEG -DUSE_ZLIB -DUSE_X3FTOOLS -DRAWLENS_MAC_DECODERS -I../third_party/LibRaw-202611 Tests/Decoders.cpp .build/libraw/libraw.a -lz -o .build/decoders
.build/decoders "$@"
