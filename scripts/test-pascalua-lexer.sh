#!/usr/bin/env bash
# Standalone Pascal-UA lexical projection and FPC compile/run gate.
# This does not alter or invoke the SENS semantic authority.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

FPC_BIN="${FPC:-fpc}"
command -v "$FPC_BIN" >/dev/null 2>&1 || {
  echo "PASCAL-UA-LEXER-BLOCKED missing Free Pascal compiler: $FPC_BIN" >&2
  exit 127
}

BUILD="$ROOT/build/pascalua-lexer"
mkdir -p "$BUILD/units" "$BUILD/bin"

timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl \
  -Fu"$ROOT/pascalua" \
  -FU"$BUILD/units" \
  -FE"$BUILD/bin" \
  -otest_pascalua_lexer \
  "$ROOT/pascalua/tests/test_lexer.pas"

timeout 20s "$BUILD/bin/test_pascalua_lexer" "$BUILD/translated_smoke.pas"

timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl \
  -FU"$BUILD/units" \
  -FE"$BUILD/bin" \
  -opascalua-smoke \
  "$BUILD/translated_smoke.pas"

actual=$(timeout 20s "$BUILD/bin/pascalua-smoke")
expected='PASCAL-UA-COMPILE-OK'
[[ "$actual" == "$expected" ]] || {
  printf 'PASCAL-UA-COMPILE-FAIL expected=%q actual=%q\n' "$expected" "$actual" >&2
  exit 1
}
echo "PASCAL-UA-COMPILE-OK backend=Free-Pascal"
