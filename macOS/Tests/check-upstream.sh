#!/bin/bash
# Maintainer-only network check. No file contents or photos are transmitted.
set -euo pipefail
cd "$(dirname "$0")/../../third_party"
export GIT_TERMINAL_PROMPT=0
raw=LibRaw-202611/UPSTREAM
jpeg=libjpeg-turbo-3.2.2/UPSTREAM
head=$(git ls-remote --exit-code https://github.com/LibRaw/LibRaw.git HEAD | awk 'NR==1 {print $1}')
tags=$(git ls-remote --tags --refs https://github.com/libjpeg-turbo/libjpeg-turbo.git)
# Select the highest numeric stable tag. x.y.90 and above are prereleases.
stable=$(echo "$tags" | python3 -c '
import sys,re
versions=[]
for line in sys.stdin:
    m=re.fullmatch(r"([a-f0-9]{40})\s+refs/tags/([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)",line.strip())
    if m:
        v=tuple(map(int,m[2].split(".")))
        if v[2]<90: versions.append((v,m[1]))
print(max(versions)[1])')
result=0
for file in "$raw" "$jpeg"; do
  expected=$(sed -n '2p' "$file")
  actual=$head
  if [ "$file" = "$jpeg" ];then actual=$stable;fi
  if [ -z "$actual" ] || [ "$actual" != "$expected" ];then
    echo "请复核 $file 并重新验证样片  当前 $expected  上游 $actual" >&2
    result=1
  else
    echo "PASS $file $actual"
  fi
done
exit "$result"
