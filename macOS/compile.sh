#!/bin/bash
set -eu
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
lib=../third_party/LibRaw-0.22.3
if [ ! -f "$lib/lib/libraw.a" ] || [ "$lib/src/decoders/decoders_libraw_dcrdefs.cpp" -nt "$lib/lib/libraw.a" ]; then bash libraw.sh; fi
mkdir -p .build
for f in common.cpp raw_engine.cpp Bridge.mm Metal.mm;do
  clang++ -fobjc-arc -std=c++17 -O3 -Wno-deprecated-declarations -I"$lib" -c "$f" -o ".build/${f%.*}.o"
done
libtool -static -o .build/libRawLens.a .build/*.o "$lib/lib/libraw.a"
