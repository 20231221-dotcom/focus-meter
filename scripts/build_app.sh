#!/bin/zsh
# FocusMeter.app を作る（Xcode 不要）。
#   ./scripts/build_app.sh            # release ビルド → build/FocusMeter.app
#   ./scripts/build_app.sh debug      # debug ビルド
#
# カメラなどの権限ダイアログは、Info.plist を持つ .app として起動したときだけ正しく表示される。
# 署名については下の codesign の部分を参照（README の「開発用の署名」も参照）。
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG" --product FocusMeter
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/FocusMeter.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FocusMeter" "$APP/Contents/MacOS/FocusMeter"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# SwiftPM がリソースバンドルを生成した場合は同梱する。
for bundle in "$BIN_DIR"/*.bundle(N); do
  cp -R "$bundle" "$APP/Contents/Resources/"
done

# キーチェーンに開発用の証明書「FocusMeter Local Development」があればそれで署名する。
# 署名が毎回同じになるため、再ビルドしてもカメラなどの許可が保たれる。無ければアドホック署名。
IDENTITY_NAME="FocusMeter Local Development"
IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk -v n="\"$IDENTITY_NAME\"" '$0 ~ n {print $2; exit}')
if [[ -n "$IDENTITY" ]]; then
  codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
  echo "Signed with: $IDENTITY_NAME"
else
  codesign --force --sign - --timestamp=none "$APP"
  echo "Signed ad-hoc（再ビルドのたびに権限の再許可が必要になることがあります）"
fi
codesign --verify --strict "$APP"
echo "Built: $(pwd)/$APP"
