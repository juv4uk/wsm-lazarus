#!/usr/bin/env bash
# Standalone Pascal-UA lexical projection gate.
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

timeout 20s "$BUILD/bin/test_pascalua_lexer"
