#!/bin/zsh
# ユニットテストを実行する。
# Xcode が無く Command Line Tools だけの環境では、Swift Testing のフレームワークの場所を明示する必要がある。
set -euo pipefail
cd "$(dirname "$0")/.."

CLT=/Library/Developer/CommandLineTools/Library/Developer
if xcode-select -p | grep -q CommandLineTools && [[ -d "$CLT/Frameworks/Testing.framework" ]]; then
  exec swift test \
    -Xswiftc -F"$CLT/Frameworks" \
    -Xlinker -F"$CLT/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT/Frameworks" \
    -Xlinker -rpath -Xlinker "$CLT/usr/lib" \
    "$@"
else
  exec swift test "$@"
fi
