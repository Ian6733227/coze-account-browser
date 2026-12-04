#!/usr/bin/env bash
# Run only with a packaged QA app and a fresh report path in the run directory.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
if [[ "$#" -ne 2 || -e "$2" ]]; then
  echo "Usage: updater-harness.sh path/to/QA.app path/to/new-report.json" >&2
  exit 2
fi
exec python3 "$ROOT/updater-harness.py" "$1" "$2"
