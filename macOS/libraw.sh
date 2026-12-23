#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export out="$PWD/.build/libraw"
export jpeg="$PWD/../third_party/libjpeg-turbo-3.2.2"
mkdir -p "$out"
rm -f "$out"/*.o "$out/libraw.a"
# The checked-in arm64 config and source list come from the upstream
# jpeg-static CMake target with NEON. No package manager at build or run time.
(
  cd "$jpeg"
  xargs -P 8 -n 1 /bin/bash -c '
    clang -O3 -DNDEBUG -Iarm64 -mmacosx-version-min=13.0 -c "$1" -o "$out/jpeg-$(basename "$1" .c).o"
  ' bash <sources.txt
)
cd ../third_party/LibRaw-202611
find src -name '*.cpp' ! -name '*_ph.cpp' -print0 | xargs -0 -P 8 -n 1 /bin/bash -c '
  clang++ -std=c++17 -O3 -DNDEBUG -DUSE_JPEG -DUSE_ZLIB -DUSE_X3FTOOLS -DRAWLENS_MAC_DECODERS -I. -I"$jpeg/arm64" -I"$jpeg/src" -w -mmacosx-version-min=13.0 -c "$1" -o "$out/$(basename "$1" .cpp).o"
' bash
libtool -static -o "$out/libraw.a" "$out"/*.o
