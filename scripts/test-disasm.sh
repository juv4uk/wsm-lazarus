#!/usr/bin/env bash
# sensdizasm == objdump на реальних ELF компіляторів (derevo D5, дві гілки, cml). Потрібні fpc, objdump, python3.
set -euo pipefail
export MSYS_NO_PATHCONV=1  # Git Bash не мангли аргументи нативних Windows-програм
cd "$(dirname "$0")/.."
T="$(mktemp -d)"; trap 'true' EXIT
TW="$T"; command -v cygpath >/dev/null 2>&1 && TW="$(cygpath -m "$T")"  # нативні Windows-програми не бачать /tmp
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -osensdizasm src/sensdizasm.lpr >"$T/b1.log" 2>&1 || { tail "$T/b1.log"; exit 1; }
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -ogen1 scripts/test-irarithderevo.pas >"$T/b2.log" 2>&1 || { tail "$T/b2.log"; exit 1; }
fpc -B -Mobjfpc -Fusrc -FU"$TW" -FE"$TW" -ogen2 scripts/test-irtwobranchless.pas >"$T/b3.log" 2>&1 || { tail "$T/b3.log"; exit 1; }
EXT=""; [ -f "$T/sensdizasm.exe" ] && EXT=".exe"
mkdir -p "$T/c1" "$T/c2"; "$T/gen1$EXT" "$TW/c1" >/dev/null 2>&1; "$T/gen2$EXT" "$TW/c2" >/dev/null 2>&1 || true
export SENSDIZASM="$TW/sensdizasm$EXT"
PY=python3; python3 -c '' >/dev/null 2>&1 || PY=python
"$PY" scripts/disasm-vs-objdump.py "$TW"/c1/*.elf "$TW"/c2/*reference.elf tests/cml-elf/*.elf
