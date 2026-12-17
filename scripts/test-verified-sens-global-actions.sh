#!/usr/bin/env bash
# Перевірка спільної WSM action model та IDE-host adapter SENS workbench.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

FPC_BIN="${FPC:-fpc}"
for tool in git timeout "$FPC_BIN"; do
  command -v "$tool" >/dev/null || {
    echo "SENS-GLOBAL-ACTIONS-BLOCK: немає $tool" >&2
    exit 127
  }
done

bash scripts/sync-global-ui-framework.sh

UNIT_DIR="$ROOT/build/m0.2/sens-global-actions-units"
BIN_DIR="$ROOT/build/m0.2/bin"
mkdir -p "$UNIT_DIR" "$BIN_DIR"

timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl \
  -Fu"$ROOT/src" \
  -Fu"$ROOT/external/wsm-desktop/ui/src" \
  -FU"$UNIT_DIR" -FE"$BIN_DIR" \
  -otest-verified-sens-global-actions \
  "$ROOT/scripts/test-verified-sens-global-actions.pas"

timeout 60s "$BIN_DIR/test-verified-sens-global-actions"

timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl \
  -Fu"$ROOT/src" \
  -Fu"$ROOT/external/wsm-desktop/ui/src" \
  -FU"$UNIT_DIR" -FE"$BIN_DIR" \
  -otest-verified-sens-ide-actions \
  "$ROOT/scripts/test-verified-sens-ide-actions.pas"

timeout 60s "$BIN_DIR/test-verified-sens-ide-actions"
