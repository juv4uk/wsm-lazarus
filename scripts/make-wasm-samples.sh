#!/usr/bin/env bash
# Зразки wasi/samples/ для спільної перевірки екосистеми (рівень witness).
# Вжиток: SENS_ORACLE_BIN=/шлях/sens bash scripts/make-wasm-samples.sh
# ім'я.out складається з відповіді ІНТЕРПРЕТАТОРА на ім'я.lisp (число -> D12 ->
# T5M), а не із запуску модуля. ім'я.sens — вхід, ім'я.code — код виходу.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."
ORACLE="${SENS_ORACLE_BIN:?задайте SENS_ORACLE_BIN}"
T="$(mktemp -d)"; TW="$T"; command -v cygpath >/dev/null 2>&1 && TW="$(cygpath -m "$T")"
trap 'rm -rf "$T"' EXIT
EXT=""; case "$(uname -s)" in MINGW*|MSYS*) EXT=".exe";; esac
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -osd5w"$EXT" src/sensd5wasm.lpr >"$T/b1.log" 2>&1 || { tail "$T/b1.log"; exit 1; }
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -ogen"$EXT" scripts/test-irarithderevo.pas >"$T/b2.log" 2>&1 || { tail "$T/b2.log"; exit 1; }
mkdir "$T/c"; "$T/gen$EXT" "$TW/c" >/dev/null
# Біти p0..p4 (від старшого) з вагами 81,27,9,3,1 — один байт T5M.
trit() { local v=$1 hi=$2 lo=$3 w=81 b=0 i; for ((i=hi;i>=lo;i--)); do b=$((b+((v>>i)&1)*w)); w=$((w/3)); done; echo "$b"; }
byte() { printf "\\$(printf '%03o' "$1")"; }
OUT=wasi/samples; mkdir -p "$OUT"
for case in 0-1 0-5 1-8 2-12 3-31; do
  n="d5-$case"
  got="$("$ORACLE" "$TW/c/$case.oracle.lisp" | tr -d '\r')"
  [[ "$got" =~ ^-?[0-9]+$ ]] && ((got>=-2048 && got<=2047)) || { echo "$n: оракул не дав числа D12: $got" >&2; exit 1; }
  u=$(( got & 4095 ))
  { byte "$(trit "$u" 11 7)"; byte "$(trit "$u" 6 2)"; byte $(( $(trit "$u" 1 0) + 26 )); } >"$OUT/$n.out"
  cmp "$OUT/$n.out" "$T/c/$case.expected.sens"
  cp "$T/c/$case.sens" "$OUT/$n.sens"
  cp "$T/c/$case.oracle.lisp" "$OUT/$n.lisp"
  rm -f "$OUT/$n.wasm"
  "$T/sd5w$EXT" --wasi-D5 "$TW/c/$case.sens" "$(cygpath -m "$PWD/$OUT/$n.wasm" 2>/dev/null || echo "$PWD/$OUT/$n.wasm")" >/dev/null
  echo 0 >"$OUT/$n.code"
  echo "$n: $got"
done
