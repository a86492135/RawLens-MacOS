#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bash compile.sh
bash Tests/check-decoders.sh "$@"
python3 Tests/make_fixture.py .build/fixtures
cat Detail.h Develop.metal > .build/Develop.metal
clang++ -fobjc-arc -std=c++17 Tests/check.mm .build/libRawLens.a -lz -framework Foundation -framework Metal -framework CoreGraphics -framework CoreImage -o .build/check
native=(.build/fixtures/*.dng)
for path in "$@"; do
  case "$path" in
    *.[Nn][Ee][Ff]|*.[Cc][Rr]3) ;;
    *) native+=("$path") ;;
  esac
done
.build/check "${native[@]}"
swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path .build/modules -import-objc-header Bridge.h Photos.swift Ratings.swift Tests/Workflow.swift .build/libRawLens.a -lc++ -lz -framework Metal -o .build/workflow
.build/workflow "$@"
swiftc -swift-version 5 -target arm64-apple-macos13.0 -O -module-cache-path .build/modules Viewer.swift Tests/Geometry.swift -o .build/geometry
.build/geometry
swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path .build/modules Updates.swift Tests/UpdateChecks.swift -o .build/update-checks
.build/update-checks
swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path .build/modules -import-objc-header Bridge.h Photos.swift Ratings.swift Viewer.swift Session.swift Tests/RatingTests.swift .build/libRawLens.a -lc++ -lz -framework Metal -o .build/ratings
.build/ratings
