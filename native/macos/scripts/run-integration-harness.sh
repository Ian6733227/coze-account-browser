#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export RUN_ID="${RUN_ID:-mac-harness-$(date +%s)-$$}"
QA_ROOT="${QA_ROOT:-$ROOT/.qa-run/$RUN_ID}"
MANIFEST="$QA_ROOT/self-test-results.json"
mkdir -p "$QA_ROOT"
"$ROOT/packaging/build.sh"
APP="$ROOT/dist/$RUN_ID/智进化 AI 聚合工作台 · 原生对照版.app"
EXE="$APP/Contents/MacOS/ZhijinhuaNativeCompare"
test -x "$EXE"
test -f "$QA_ROOT/ownership-manifest.json"
python3 "$ROOT/scripts/run-synthetic-phases.py" "$EXE" "$QA_ROOT" "$ROOT/Sources/ZhijinhuaNativeCompareApp/Resources/fixtures/platform-home.html"
python3 "$ROOT/scripts/updater-harness.py" "$APP" "$QA_ROOT/self-test-updater.json"
