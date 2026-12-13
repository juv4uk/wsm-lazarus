#!/usr/bin/env bash
# sensd5wasm: фізичні D5-вирази -> WASI-модулі; wasmtime 51.0.0 має дати байти expected.sens точно.
# Потрібні fpc і wasmtime (WASMTIME=шлях або в PATH). Це не приймальний гейт #1100, а доказ механізму.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."
WT="${WASMTIME:-wasmtime}"
[ "$("$WT" --version | cut -d' ' -f2)" = "51.0.0" ] || { echo "потрібен wasmtime 51.0.0" >&2; exit 1; }
T="$(mktemp -d)"; TW="$T"; command -v cygpath >/dev/null 2>&1 && TW="$(cygpath -m "$T")"
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -osd5w src/sensd5wasm.lpr >"$T/b1.log" 2>&1 || { tail "$T/b1.log"; exit 1; }
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -ogen1 scripts/test-irarithderevo.pas >"$T/b2.log" 2>&1 || { tail "$T/b2.log"; exit 1; }
EXT=""; [ -f "$T/sd5w.exe" ] && EXT=".exe"
mkdir -p "$T/c"; "$T/gen1$EXT" "$TW/c" >/dev/null 2>&1
ok=0; bad=0
for f in "$T"/c/*.sens; do
  b="$(basename "$f" .sens)"; case "$b" in *expected*) continue;; esac
  [ -f "$T/c/$b.expected.sens" ] || continue
  if "$T/sd5w$EXT" --wasi-D5 "$TW/c/$b.sens" "$TW/c/$b.wasm" >/dev/null 2>&1 \
     && "$WT" run "$TW/c/$b.wasm" >"$T/c/$b.out" 2>/dev/null && cmp -s "$T/c/$b.out" "$T/c/$b.expected.sens"; then ok=$((ok+1)); else bad=$((bad+1)); echo "ПОМИЛКА $b"; fi
done
echo "WASM-D5 ok=$ok bad=$bad"
[ "$bad" = 0 ] && [ "$ok" -ge 32 ]
