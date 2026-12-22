#!/bin/bash
set -eu
cd "$(dirname "$0")/../third_party/LibRaw-0.22.3"
mkdir -p object lib
make -B -s -j8 -f Makefile.mingw library CXX=clang++ CFLAGS="-std=c++17 -O3 -ULIBRAW_NOTHREADS -DNDEBUG -DUSE_ZLIB -I. -w -mmacosx-version-min=13.0"
