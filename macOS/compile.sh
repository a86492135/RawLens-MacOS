#!/bin/bash
set -eu
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
lib=../third_party/LibRaw-202611
archive=.build/libraw/libraw.a
if [ ! -f "$archive" ] || [ libraw.sh -nt "$archive" ] || [ -n "$(find "$lib" ../third_party/libjpeg-turbo-3.2.2 -type f -newer "$archive" -print -quit)" ]; then
  bash libraw.sh
fi
mkdir -p .build
for f in common.cpp raw_engine.cpp Bridge.mm Metal.mm;do
  clang++ -fobjc-arc -std=c++17 -O3 -Wno-deprecated-declarations -DUSE_JPEG -DUSE_X3FTOOLS -DUSE_ZLIB -DRAWLENS_MAC_DECODERS -I"$lib" -c "$f" -o ".build/${f%.*}.o"
done
libtool -static -o .build/libRawLens.a .build/*.o "$archive"
