#!/usr/bin/env bash
# Збирає корпус ELF64, які реально народжують наявні тести, і перетворює їх на
# нативні PE64 (.exe). Еталон — справжній запуск ELF на Linux (stdout + код).
# Windows-прогін (scripts/verify-pe-corpus.ps1) мусить дати той самий stdout і код.
#
# Спосіб: кожен тест створює тимчасові каталоги й стирає їх на виході. Тут `rm`
# зроблено порожньою bash-функцією (export -f), тож каталоги лишаються; після
# прогону ми шукаємо в них файли з магією \x7fELF. Тест може впасти на половині —
# це не страшно: збирається все, що встигло з'явитись.
#
# Використання: harvest-elf-corpus.sh ВИХІД [ШАБЛОН_СКРИПТІВ] [ЛІМІТ_СЕКУНД_НА_ТЕСТ]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mkdir -p "$1" && cd "$1" && pwd)"
PATTERN="${2:-test-*.sh}"
LIMIT="${3:-300}"
cd "$ROOT"
mkdir -p "$OUT/work" "$OUT/exe" "$OUT/bin" "$OUT/units"

fpc -B -Mobjfpc -Fu"$ROOT/src" -FU"$OUT/units" -FE"$OUT/bin" -osenself2pe \
  "$ROOT/src/senself2pe.lpr" >"$OUT/build-e2p.log" 2>&1 || { cat "$OUT/build-e2p.log" >&2; exit 1; }

rm() { :; }
export -f rm

mapfile -t SCRIPTS < <(grep -l -E '\.elf|-elf' scripts/$PATTERN 2>/dev/null | grep -v 'oracle' | sort)
echo "HARVEST scripts=${#SCRIPTS[@]}"
for s in "${SCRIPTS[@]}"; do
  n="$(basename "$s" .sh)"
  mkdir -p "$OUT/work/$n"
  ( TMPDIR="$OUT/work/$n" timeout "$LIMIT" bash "$s" >"$OUT/work/$n.log" 2>&1 ) || true
done
unset -f rm

: >"$OUT/manifest.tsv"
i=0; ok=0; skipped=0
declare -A SEEN
while IFS= read -r f; do
  [ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" = "7f454c46" ] || continue
  h="$(sha256sum "$f" | cut -d' ' -f1)"
  [ -n "${SEEN[$h]:-}" ] && continue; SEEN[$h]=1
  i=$((i+1)); id="$(printf '%04d' "$i")"
  cp "$f" "$OUT/exe/$id.elf"; chmod +x "$OUT/exe/$id.elf"
  src="${f#"$OUT/work/"}"
  if ! "$OUT/bin/senself2pe" "$OUT/exe/$id.elf" "$OUT/exe/$id.exe" >"$OUT/exe/$id.conv" 2>&1; then
    printf '%s\tCONV-FAIL\t%s\t%s\n' "$id" "$(tr '\n' ' ' <"$OUT/exe/$id.conv" | cut -c1-120)" "$src" >>"$OUT/manifest.tsv"
    skipped=$((skipped+1)); continue
  fi
  timeout 5 "$OUT/exe/$id.elf" <"/dev/null" >"$OUT/exe/$id.out" 2>/dev/null; rc=$?
  if [ "$rc" = 124 ] || [ "$rc" -ge 126 ]; then
    rm -f "$OUT/exe/$id.exe"; printf '%s\tLINUX-RUN-FAIL\trc=%s\t%s\n' "$id" "$rc" "$src" >>"$OUT/manifest.tsv"
    skipped=$((skipped+1)); continue
  fi
  echo "$rc" >"$OUT/exe/$id.rc"
  printf '%s\tOK\trc=%s\t%s\n' "$id" "$rc" "$src" >>"$OUT/manifest.tsv"
  ok=$((ok+1))
done < <(find "$OUT/work" -type f -size -3000k 2>/dev/null | sort)
echo "HARVEST-OK unique=$i exe=$ok skipped=$skipped"
