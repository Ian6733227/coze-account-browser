#!/usr/bin/env bash
# Runs on M2 against QA bundle + synthetic data root only. Never touches Electron defaults.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN_ID="native-compare-harness-$(date +%s)-$$"
QA_ROOT="/tmp/${RUN_ID}"
MANIFEST="$QA_ROOT/ownership-manifest.json"
mkdir -p "$QA_ROOT"
echo "{\"runId\":\"$RUN_ID\",\"paths\":[\"$QA_ROOT\"]}" > "$MANIFEST"
export QA_ROOT
"$ROOT/packaging/build.sh"
APP="$ROOT/dist/智进化 AI 聚合工作台 · 原生对照版.app"
CLI="$APP/Contents/MacOS/zhijinhua-native-compare"
"$APP/Contents/MacOS/ZhijinhuaNativeCompare" --data-root "$QA_ROOT" &
PID=$!
echo "$PID" > "$QA_ROOT/pidfile"
sleep 2
"$CLI" --data-root "$QA_ROOT" status
"$CLI" --data-root "$QA_ROOT" accounts
kill "$PID" || true
rm -rf "$QA_ROOT"
echo "Harness complete (synthetic root removed)."