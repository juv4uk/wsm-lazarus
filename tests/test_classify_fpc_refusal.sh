#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Контракт класифікатора відмов: кожен тип відмови дає своє слово, і жоден
# текст компілятора не провалюється в «цілі немає» мовчки.
#
# Навіщо: зонд довгий час мав один присудок на всі невдачі. Цей тест фіксує,
# що різні причини розрізняються, бо лікуються вони по-різному.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
classifier="$root/scripts/classify-fpc-refusal.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
check() {
  local name="$1" expected="$2" text="$3"
  printf '%s\n' "$text" > "$tmp/log"
  local got
  got="$(bash "$classifier" "$tmp/log")"
  if [ "$got" = "$expected" ]; then
    printf 'ok   %-28s -> %s\n' "$name" "$got"
  else
    printf 'FAIL %-28s -> %s (expected %s)\n' "$name" "$got" "$expected" >&2
    fail=$((fail + 1))
  fi
}

check "illegal parameter" unsupported-flag \
  'Error: Illegal parameter: -iT'

check "cross compiler missing" cross-compiler-missing \
  'Free Pascal Compiler version 3.2.2
Fatal: Can'"'"'t find ppcrosswasm32'

check "rtl units missing" units-missing \
  'Fatal: Can'"'"'t find unit system used by probe'

check "target name unknown" target-absent \
  'Error: Target not supported: wasm32-wasi'

check "some other refusal" unrecognised-refusal \
  'probe.pas(12,3) Error: Identifier not found "Foo"'

check "clean build" no-refusal \
  'Free Pascal Compiler version 3.2.2
Linking wasi-probe-wasm32.wasm
42 lines compiled'

# Порожній лог — це не відмова, а відсутність інформації.
check "empty log" no-refusal ''

if [ "$fail" -ne 0 ]; then
  printf '\n%d перевірок провалено\n' "$fail" >&2
  exit 1
fi
printf '\nкласифікатор відмов: усі перевірки пройдено\n'
