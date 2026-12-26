#!/usr/bin/env bash
# Фізичний census визначень Core1 без спроби прив'язати числові D12 як D10.
# Структуру читає наявний wide D2 parser; доменом перевіряється лише D4 голова.
set -Eeuo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

FPC_BIN=${FPC:-fpc}
command -v "$FPC_BIN" >/dev/null || {
  echo 'CORE1-CENSUS-BLOCKED: немає Free Pascal' >&2
  exit 127
}

PIN=2c498b35af53c085450eac6f51b87facf7f9aa47
SENS=external/sens/lib/core1.sens
timeout 180s bash scripts/sync-authority.sh
timeout 120s bash scripts/check-pin.sh
test "$(git -C external/sens rev-parse HEAD)" = "$PIN"
test -s "$SENS"

mkdir -p build/core1pok/bin build/core1pok/units
timeout 240s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl -gh \
  -Fu"$ROOT/src" -FU"$ROOT/build/core1pok/units" \
  -FE"$ROOT/build/core1pok/bin" -otest-core1-definition-census \
  "$ROOT/scripts/test-core1-definition-census.pas" \
  > build/core1pok/build.txt 2>&1 || {
    tail -n 80 build/core1pok/build.txt >&2
    exit 1
  }

TMP=$(mktemp -d)
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT
RC=0
timeout 120s "$ROOT/build/core1pok/bin/test-core1-definition-census" "$SENS" \
  > "$TMP/census.txt" 2> "$TMP/census.stderr.txt" || RC=$?
cp "$TMP/census.txt" build/core1pok/census.txt
cp "$TMP/census.stderr.txt" build/core1pok/census.stderr.txt
{
  printf 'pinned_sens=%s\n' "$PIN"
  printf 'fpc_version=%s\n' "$("$FPC_BIN" -iV)"
  printf 'census_exit=%s\n' "$RC"
} > build/core1pok/commands.txt

if [ "$RC" -ne 0 ]; then
  echo 'CORE1-CENSUS-FAIL: exact pinned D2 census did not pass' >&2
  cat "$TMP/census.stderr.txt" >&2
  cat "$TMP/census.txt" >&2
  exit "$RC"
fi
grep -Fxq 'CORE1-CENSUS-PASS definitions=129 roots=129 head=D4:0011 opaque-D12=11 leaves=20143 D12-binding=NONE D12-semantics=NOT-CLAIMED' "$TMP/census.txt"
cat "$TMP/census.txt"
