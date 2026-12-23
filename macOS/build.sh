#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
if [ "${FAST:-}" != 1 ]; then bash compile.sh; fi
app="${1:-$PWD/dist/RawLens.app}"
out="$app/Contents"
res="$out/Resources"
mkdir -p "$out/MacOS" "$res" .build/Icon.iconset
cp Info.plist "$out/"
cp ../LICENSE ../THIRD_PARTY.md ../third_party/LibRaw-0.22.3/{COPYRIGHT,LICENSE.LGPL,LICENSE.CDDL} "$res/"
cat Detail.h Develop.metal > "$res/Develop.metal"
for i in 16 32 128 256 512;do
  for n in 1 2;do
    suffix="";if [ "$n" = 2 ];then suffix="@2x";fi
    sips -z $((i*n)) $((i*n)) ../docs/RawLens.png --out ".build/Icon.iconset/icon_${i}x${i}${suffix}.png" >/dev/null
  done
done
python3 pack_icon.py "$res/RawLens.icns"
swiftc ${EXTRA:-} -swift-version 5 -target arm64-apple-macos13.0 -O -whole-module-optimization -module-cache-path .build/modules -import-objc-header Bridge.h *.swift .build/libRawLens.a -lc++ -lz -framework Metal -framework CoreImage -o "$out/MacOS/RawLens"
codesign --force -s - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
echo "$app"
