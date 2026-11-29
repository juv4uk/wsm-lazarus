#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Контракт скрипта збирання крос-компілятора — без самого збирання.
#
# Навіщо: справжнє збирання FPC займає 20+ хвилин і потребує мережі до gitlab,
# тому в CI його не прогнати на кожен коміт. Але саме тому скрипт мусить мати
# дешеву перевірку, і ця перевірка мусить відрізняти «немає інструмента» від
# «є все». Скрипт, який у --check каже «ок» без make і fpc, — це ще один
# зелений гейт, що нічого не доводить.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$root/scripts/build-fpc-wasip1.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
note() { printf '%s\n' "$*"; }
bad()  { printf 'FAIL %s\n' "$*" >&2; fail=$((fail + 1)); }

# 1. Без аргументів — відмова з кодом 2 і підказкою.
if bash "$script" >"$tmp/out" 2>&1; then
    bad "no arguments should fail"
else
    [ "$?" -eq 2 ] || bad "no arguments should exit 2"
    grep -q 'usage:' "$tmp/out" || bad "no arguments should print usage"
fi

# 2. Невідомий аргумент — відмова, а не мовчазне ігнорування.
if bash "$script" --frobnicate >"$tmp/out" 2>&1; then
    bad "unknown argument should fail"
else
    grep -q 'unknown argument' "$tmp/out" || bad "unknown argument should be named"
fi

# 3. --check у середовищі без make і fpc мусить сказати, ЧОГО не вистачає.
#    Порожній PATH гарантує, що їх немає, хоч би що стояло в системі.
if env PATH=/usr/bin:/bin bash "$script" --check >"$tmp/out" 2>&1; then
    # Якщо в цьому образі make і fpc усе-таки є, --check законно проходить.
    grep -q 'умови виконано' "$tmp/out" || bad "--check passed without saying the conditions were met"
else
    grep -qE 'MISS +(make|fpc)' "$tmp/out" || bad "--check failed without naming the missing tool"
    grep -q 'не вистачає' "$tmp/out" || bad "--check failed without a summary"
fi

# 4. --check без --build не має збирати: жодного запуску make.
if grep -q '== збирання' "$tmp/out"; then
    bad "--check must not start the build"
fi

# 5. План мусить називати ціль wasip1, а не старе wasi: саме на перейменуванні
#    ламалися попередні спроби.
if ! grep -q 'wasm32-wasip1' "$tmp/out"; then
    bad "the plan should name the wasip1 target explicitly"
fi

if [ "$fail" -ne 0 ]; then
    printf '\n%d перевірок провалено\n' "$fail" >&2
    exit 1
fi
note "скрипт збирання: усі перевірки пройдено"
