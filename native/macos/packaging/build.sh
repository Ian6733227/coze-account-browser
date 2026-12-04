#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN_ID="${RUN_ID:-$(date +%s)-$$}"
DIST="$ROOT/dist/$RUN_ID"
QA_BUNDLE_ID="${QA_BUNDLE_ID:-cn.zhijinhua.workbench.nativecompare.qa.${RUN_ID}}"
QA_ROOT="${QA_ROOT:-$ROOT/.qa-run/$RUN_ID}"
CORE_RES="$ROOT/Sources/NativeCompareCore/Resources"
mkdir -p "$DIST" "$QA_ROOT" "$CORE_RES"
cp -f "$ROOT/../shared/"*.json "$CORE_RES/"
cp -f "$ROOT/../shared/update-public-key.pem" "$CORE_RES/" 2>/dev/null || cp -f "$ROOT/../../embedded/src/update-public-key.pem" "$CORE_RES/"
cd "$ROOT"
swift build -c release --jobs 2 --product ZhijinhuaNativeCompare
swift build -c release --jobs 2 --product zhijinhua-native-compare
APP="$DIST/智进化 AI 聚合工作台 · 原生对照版.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/ZhijinhuaNativeCompare" "$APP/Contents/MacOS/"
cp ".build/release/zhijinhua-native-compare" "$APP/Contents/MacOS/"
for bundle in .build/release/*.bundle; do
  test -d "$bundle"
  cp -R "$bundle" "$APP/Contents/Resources/"
done
if [[ -f "$ROOT/Sources/ZhijinhuaNativeCompareApp/Resources/App.icns" ]]; then
  cp "$ROOT/Sources/ZhijinhuaNativeCompareApp/Resources/App.icns" "$APP/Contents/Resources/App.icns"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIdentifier</key><string>${QA_BUNDLE_ID}</string>
  <key>CFBundleName</key><string>智进化 AI 聚合工作台 · 原生对照版</string>
  <key>CFBundleExecutable</key><string>ZhijinhuaNativeCompare</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleIconFile</key><string>App</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - --deep --timestamp=none "$APP"
cat > "$QA_ROOT/ownership-manifest.json" <<JSON
{"runId":"$RUN_ID","bundleId":"$QA_BUNDLE_ID","app":"$APP","dataRoot":"$QA_ROOT","dist":"$DIST"}
JSON
echo "Built $APP"
echo "QA_ROOT=$QA_ROOT"