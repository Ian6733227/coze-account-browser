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
echo "{\"runId\":\"$RUN_ID\",\"dataRoot\":\"$QA_ROOT\",\"app\":\"$APP\"}" > "$QA_ROOT/ownership-manifest.json"
set +e
"$EXE" --data-root "$QA_ROOT" --synthetic --self-test --qa-manifest "$MANIFEST" &
APP_PID=$!
printf '%s\n' "$APP_PID" > "$QA_ROOT/app.pid"
wait "$APP_PID"
CODE=$?
set -e
test -f "$MANIFEST" || { echo "self-test manifest missing at $MANIFEST"; exit 1; }
echo "Integration harness done exit=$CODE results=$MANIFEST"
exit "$CODE"