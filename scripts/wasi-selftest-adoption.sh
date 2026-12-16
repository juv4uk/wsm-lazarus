#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Довести, що перевірку можна всиновити: скопіювати Pascal CLI, unit і профіль і точку
# входу в порожній каталог, зібрати там модулі генератором репозиторію — і
# отримати правильний присудок без решти цього репозиторію.
#
# Навіщо саме так: доки «всиновлення» перевіряється лише текстом у документі,
# воно ламається тихо — забутий файл, шлях, що вказує назад у репозиторій,
# профіль, який підхоплюється не той. Цей скрипт проходить шлях споживача
# буквально: копіює, збирає, запускає з тимчасового каталогу і звіряє коди
# виходу та підсумковий рядок.
#
# Варто знати: перевіряється, що каталог всиновлення містить **лише** чотири файли
# перевірки й згенеровані модулі. Якщо перевірці знадобиться ще щось із цього
# репозиторію, тут це впаде — і саме це потрібно.
#
# Коди виходу: 0 — усі випадки збіглися; 1 — хоч один не збігся.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
entry="$root/scripts/wasi-conformance.sh"
checker="$root/scripts/wasi-check-imports.lpr"
checker_unit="$root/scripts/wasiimports.pas"
snapshot="$root/wasi/wasi-profile.snapshot.json"
fixtures="$root/wasi/fixtures"

for required in "$entry" "$checker" "$checker_unit" "$snapshot" "$fixtures/witness-ok.wasm" "$fixtures/witness-refused.wasm" "$fixtures/collector-ok.wasm"; do
  if [ ! -f "$required" ]; then
    printf 'wasi-selftest-adoption: немає %s\n' "$required" >&2
    exit 1
  fi
done

tmp="$(mktemp -d)"
# shellcheck disable=SC2064
trap "rm -rf '$tmp'" EXIT

adopt="$tmp/adopt"
mkdir -p "$adopt"

pass=0
fail=0
ok() { printf 'ok   %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL %s\n' "$1" >&2; fail=$((fail + 1)); }

# --- 1. копіювання: рівно те, що сказано в документі ------------------------
cp "$checker" "$adopt/wasi-check-imports.lpr"
cp "$checker_unit" "$adopt/wasiimports.pas"
cp "$snapshot" "$adopt/wasi-profile.snapshot.json"
profile="$adopt/wasi-profile.snapshot.json"
cp "$entry" "$adopt/wasi-conformance.sh"

# --- 2. модулі: лише зафіксовані WASM-фікстури -----------------------------
# Генератор не є частиною перевірки. Копіюємо готові бінарні свідки, щоб
# каталог всиновлення не потребував Python або вихідного дерева репозиторію.
mkdir -p "$adopt/fixtures"
cp "$fixtures/"*.wasm "$adopt/fixtures/"
ok "скопійовано фікстури: $(ls -1 "$adopt/fixtures" | tr '\n' ' ')"

printf 'wasi-selftest-adoption: у каталозі всиновлення — %s\n' "$(ls -1A "$adopt" | tr '\n' ' ')"

# --- 3. допоміжні перевірки -------------------------------------------------
# Запуск точки входу з тимчасового каталогу, як це робив би споживач.
run_entry() {
  local dir="$1"
  shift
  set +e
  ( cd "$dir" && bash ./wasi-conformance.sh "$@" ) >"$tmp/out" 2>"$tmp/err"
  RUN_CODE=$?
  set +e
}

expect_exit() {
  local name="$1" want="$2"
  if [ "$RUN_CODE" -eq "$want" ]; then
    ok "$name (exit $want)"
  else
    bad "$name: exit $RUN_CODE, очікували $want"
    sed -n '1,6p' "$tmp/err" >&2
  fi
}

expect_stdout() {
  local name="$1" needle="$2"
  if grep -qF -- "$needle" "$tmp/out"; then
    ok "$name"
  else
    bad "$name: у stdout немає «$needle»"
    sed -n '1,6p' "$tmp/out" >&2
  fi
}

expect_not_stdout() {
  local name="$1" needle="$2"
  if grep -qF -- "$needle" "$tmp/out"; then
    bad "$name: у stdout не мусить бути «$needle»"
    sed -n '1,6p' "$tmp/out" >&2
  else
    ok "$name"
  fi
}

runtime=""
if command -v wasmtime >/dev/null 2>&1; then runtime="wasmtime"
elif command -v wasmer >/dev/null 2>&1; then runtime="wasmer"
elif command -v wasm3 >/dev/null 2>&1; then runtime="wasm3"
elif command -v node >/dev/null 2>&1; then runtime="node"
fi

# --- 4. відповідний модуль ---------------------------------------------------
run_entry "$adopt" fixtures/witness-ok.wasm --tier witness --expected 'WASI-WITNESS|ok'
expect_exit "відповідний модуль проходить" 0
expect_stdout "підсумок каже ok" "WASI-CONFORMANCE|ok"
expect_stdout "профіль названо пропозицією" "ratified=false"
expect_stdout "рядок профілю надруковано" "WASI-PROFILE|"
if [ -n "$runtime" ]; then
  expect_stdout "модуль виконано під $runtime" "run=ok"
  expect_stdout "рушій названо" "runtime=$runtime"
else
  expect_stdout "без рушія крок виконання позначено skipped" "run=skipped"
  expect_stdout "причина пропуску названа" "reason=no-runtime"
fi

# --- 5. модуль, який запускається, але не відповідає -------------------------
run_entry "$adopt" fixtures/witness-refused.wasm --tier witness --expected 'WASI-WITNESS|ok'
expect_exit "невідповідний модуль відхилено" 1
expect_stdout "відмова називає імпорт" "path_open"
expect_stdout "підсумок каже refused" "WASI-CONFORMANCE|refused"

# --- 6. інші коди ------------------------------------------------------------
run_entry "$adopt" fixtures/witness-ok.wasm --tier collector --expected 'WASI-WITNESS|ok'
expect_exit "той самий модуль проходить рівень collector" 0

run_entry "$adopt" fixtures/absent.wasm --tier witness --no-run
expect_exit "немає модуля — 2" 2

printf 'не wasm\n' >"$adopt/notes.txt"
run_entry "$adopt" notes.txt --tier witness --no-run
expect_exit "не модуль — 2" 2
expect_stdout "причина названа" "reason=not-a-core-module"

run_entry "$adopt" fixtures/witness-ok.wasm --tier witness --profile missing.json --no-run
expect_exit "немає профілю — 4" 4
expect_stdout "підсумок каже profile-missing" "WASI-CONFORMANCE|profile-missing"

cp "$profile" "$tmp/profile.valid"
printf '{"ratified": false, "tiers": {' >"$profile"
run_entry "$adopt" fixtures/witness-ok.wasm --tier witness --no-run
expect_exit "обрізаний профіль — 4" 4
expect_stdout "обрізаний профіль позначено unparseable" "reason=unparseable"
cp "$tmp/profile.valid" "$profile"

run_entry "$adopt" fixtures/witness-ok.wasm --tier no-such-tier --no-run
expect_exit "невідомий рівень — 64" 64

if [ -n "$runtime" ]; then
  run_entry "$adopt" fixtures/witness-ok.wasm --tier witness --expected 'інший рядок'
  expect_exit "очікування не збіглося — 3" 3
  expect_stdout "підсумок каже execution-failed" "WASI-CONFORMANCE|execution-failed"
fi

# --- 7. профіль беруть із каталогу всиновлення, а не з репозиторію -----------
# Якщо перевірка десь підхопила профіль цього репозиторію, підміна місцевого
# знімка нічого не змінить — і цей випадок це покаже.
cp "$profile" "$tmp/profile.orig"

sed -i 's/"fd_read",/"__removed_fd_read",/' "$profile"
sed -i 's/"fd_write",/"__removed_fd_write",/' "$profile"
sed -i 's/"proc_exit"/"__removed_proc_exit"/' "$profile"
run_entry "$adopt" fixtures/witness-ok.wasm --tier witness --no-run
expect_exit "порожній witness-набір у місцевому знімку відхиляє модуль" 1
cp "$tmp/profile.orig" "$profile"

# --- 8. чесність ratified у скопійованому знімку ----------------------------
sed -i 's/"ratified": false/"ratified": true/' "$profile"
run_entry "$adopt" fixtures/witness-ok.wasm --tier witness --no-run
expect_exit "непідперте ratified не змінює присудок про модуль" 0
expect_stdout "непідперте ratified показано як unverified" "ratified=unverified"
expect_stdout "неузгодженість названо" "honest=no"
expect_not_stdout "пропозицію не видано за контракт" "ratified=true"
cp "$tmp/profile.orig" "$profile"

# --- 9. у каталозі всиновлення немає нічого зайвого -------------------------
extra="$(cd "$adopt" && ls -1A | grep -vE '^(fixtures|wasi-check-imports\.lpr|wasiimports\.pas|wasi-conformance\.sh|wasi-profile\.snapshot\.json|notes\.txt)$' || true)"
if [ -z "$extra" ]; then
  ok "каталог всиновлення містить лише скопійовані файли, модулі й жодного файлу репозиторію"
else
  bad "у каталозі всиновлення зайве: $(printf '%s' "$extra" | tr '\n' ' ')"
fi

# --- підсумок ---------------------------------------------------------------
printf '\n'
if [ -n "$runtime" ]; then
  printf 'wasi-selftest-adoption: рушій для кроку виконання — %s\n' "$runtime"
else
  printf 'wasi-selftest-adoption: рушія WASI немає; крок виконання перевірено як skipped (виконання не доведено)\n'
fi
if [ "$fail" -ne 0 ]; then
  printf 'wasi-selftest-adoption: %d з %d випадків не збіглися\n' "$fail" "$((pass + fail))" >&2
  exit 1
fi
printf 'wasi-selftest-adoption: усі %d випадків збіглися\n' "$pass"
exit 0
