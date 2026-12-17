#!/usr/bin/env bash
# #866: лише FPC-компіляція і прямий виклик того самого wsm.nativeeval.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FPC_BIN=${FPC:-fpc}
BIN_DIR="$ROOT/build/m0.2/bin"
UNIT_DIR="$ROOT/build/m0.2/nativeeval-closure-witness-units"

command -v "$FPC_BIN" >/dev/null 2>&1 || {
  echo "NATIVEEVAL-CLOSURE-WITNESS-FAIL missing FPC: $FPC_BIN" >&2
  exit 127
}
test -d "$ROOT/external/sens/lib/domains" || {
  echo "NATIVEEVAL-CLOSURE-WITNESS-FAIL missing pinned external/sens domains" >&2
  exit 2
}
mkdir -p "$BIN_DIR" "$UNIT_DIR"

"$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl -gh \
  -Fu"$ROOT/src" -FU"$UNIT_DIR" -FE"$BIN_DIR" \
  -otest-nativeeval-closure-witness \
  "$ROOT/scripts/test-nativeeval-closure-witness.pas"

(cd "$ROOT" && "$BIN_DIR/test-nativeeval-closure-witness" external/sens)
