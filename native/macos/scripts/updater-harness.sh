#!/usr/bin/env bash
# QA updater harness — run on M2/CI only. Does not install to /Applications.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN_ID="updater-qa-${PPID}-$(date +%s)"
WORK="${TMPDIR:-/tmp}/native-updater-qa-${RUN_ID}"
mkdir -p "$WORK"
cleanup() { [[ -d "$WORK" ]] && rm -rf "$WORK"; }
trap cleanup EXIT

echo "== Swift unit tests (UpdaterTests) =="
cd "$ROOT"
swift test --filter UpdaterTests 2>&1

echo "== Updater QA layout =="
OWNED_ROOT="$WORK/owned-root"
mkdir -p "$OWNED_ROOT"
echo '{"allowedOrigin":"http://127.0.0.1:49201"}' > "$OWNED_ROOT/qa-download.marker"

cat <<EOF
Harness prepared owned root: $OWNED_ROOT
Next steps (owner/Codex):
  1. Build candidate 0.1.0 + 0.1.1 .app fixtures into $WORK/apps/
  2. Start loopback zip server at http://127.0.0.1:49201 per qa-download.marker
  3. Stage via NativeUpdateService.checkAndStage (QA trust + contract)
  4. copyHelperExecutable → run UpdateHelperCLI with plan JSON
  5. Assert shutdown-receipt.json + swap + data marker preserved
Formal feed/install remains disabled (defaultChannelPublished=false).
EOF