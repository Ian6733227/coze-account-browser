#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
QA_BUNDLE_ID="${QA_BUNDLE_ID:-cn.zhijinhua.workbench.nativecompare.qa.${RANDOM}}"
QA_ROOT="${QA_ROOT:-$ROOT/.qa-run/$(date +%s)-$$}"
mkdir -p "$DIST" "$QA_ROOT"
cp -f "$ROOT/../shared/"*.json "$ROOT/Sources/NativeCompareCore/Resources/"
cp -f "$ROOT/../shared/"*.pem "$ROOT/Sources/NativeCompareCore/Resources/" 2>/dev/null || true
cd "$ROOT"
swift build -c release --product ZhijinhuaNativeCompare
swift build -c release --product zhijinhua-native-compare
APP="$DIST/智进化 AI 聚合工作台 · 原生对照版.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/ZhijinhuaNativeCompare" "$APP/Contents/MacOS/"
cp ".build/release/zhijinhua-native-compare" "$APP/Contents/MacOS/"
if [[ -f "$ROOT/../shared/../../embedded/assets/ZhijinhuaApp.icns" ]]; then
  cp "$ROOT/../shared/../../embedded/assets/ZhijinhuaApp.icns" "$APP/Contents/Resources/App.icns"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>${QA_BUNDLE_ID}</string>
  <key>CFBundleName</key><string>智进化 AI 聚合工作台 · 原生对照版</string>
  <key>CFBundleExecutable</key><string>ZhijinhuaNativeCompare</string>
  <key>CFBundleShortVersionString</key><string>0.1.0-nativecompare</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - --deep "$APP" || true
echo "Built $APP with QA_ROOT=$QA_ROOT bundleId=$QA_BUNDLE_ID"