#!/usr/bin/env bash
# G6.269 — захист енергетичного FPC-бюджету від неврахованого YAML on:.
# Перевіряємо лише форму тригерів, яку бюджетний gate уміє рахувати.
# Невідомий синтаксис відхиляємо, а не вгадуємо; легкі workflow не зачіпаємо.
# Цей тест не вимірює енергію і не доводить семантику SENS.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOWS="$ROOT/.github/workflows"

FORM_PROBLEM=""
check_form() {
  local text="$1" line in_on=0 keys=0 children=0
  FORM_PROBLEM=""

  [[ "$text" == *fp-compiler* ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == on:* || "$line" == '"on":'* || "$line" == "'on':"* ]]; then
      keys=$((keys + 1))
      if (( keys > 1 )); then
        FORM_PROBLEM='очікувався рівно один верхньорівневий ключ on:'
        return 1
      fi
      if [[ ! "$line" =~ ^on:[[:space:]]*(#.*)?$ ]]; then
        FORM_PROBLEM='короткий/закавичений on: не враховується бюджетом'
        return 1
      fi
      in_on=1
      continue
    fi

    if (( in_on )) && [[ "$line" =~ ^[^[:space:]#] ]]; then
      in_on=0
    fi

    if (( in_on )); then
      [[ -z "${line//[[:space:]]/}" ]] && continue
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      if [[ "$line" =~ ^\ \ ([a-zA-Z_][a-zA-Z_0-9]*): ]]; then
        children=$((children + 1))
      elif [[ "$line" == "  "* ]] && [[ "$line" != "    "* ]]; then
        FORM_PROBLEM='on: має невраховану форму дочірнього тригера'
        return 1
      fi
    fi
  done <<< "$text"

  if (( keys != 1 )); then
    FORM_PROBLEM='очікувався рівно один верхньорівневий ключ on:'
    return 1
  fi
  if (( children == 0 )); then
    FORM_PROBLEM='on: не має жодного тригера у формі двох пробілів'
    return 1
  fi
  return 0
}

CHECKS=0
ok() { CHECKS=$((CHECKS + 1)); printf 'FPC-ТРИГЕР-OK %s\n' "$*"; }
bad() { printf 'FPC-ТРИГЕР-ЗБІЙ %s\n' "$*" >&2; exit 1; }

expect_fixture() {
  local label="$1" expected="$2" fixture actual
  fixture="$(cat)"
  if check_form "$fixture"; then actual=true; else actual=false; fi
  [[ "$actual" == "$expected" ]] || bad "$label: очікувалося $expected, отримано $actual ($FORM_PROBLEM)"
  ok "$label"
}

expect_fixture 'правильний-ручний' true <<'YAML'
on:
  workflow_dispatch:
jobs:
  a: fp-compiler
YAML
expect_fixture 'правильний-push' true <<'YAML'
on:
  push:
    branches: [main]
jobs:
  a: fp-compiler
YAML
expect_fixture 'коментар' true <<'YAML'
# on: [push]
on:
  schedule:
    - cron: "5 3 * * *"
jobs:
  a: fp-compiler
YAML
expect_fixture 'короткий-список' false <<'YAML'
on: [push, pull_request]
jobs:
  a: fp-compiler
YAML
expect_fixture 'коротка-мапа' false <<'YAML'
on: {push: {}}
jobs:
  a: fp-compiler
YAML
expect_fixture 'закавичений-ключ' false <<'YAML'
"on":
  push:
jobs:
  a: fp-compiler
YAML
expect_fixture 'список-на-новому-рядку' false <<'YAML'
on:
  - push
jobs:
  a: fp-compiler
YAML
expect_fixture 'порожній-блок' false <<'YAML'
on:
jobs:
  a: fp-compiler
YAML
expect_fixture 'пробіл-перед-двокрапкою' false <<'YAML'
on :
  push:
jobs:
  a: fp-compiler
YAML
expect_fixture 'без-on' false <<'YAML'
jobs:
  a: fp-compiler
YAML
expect_fixture 'легкий-workflow' true <<'YAML'
on: [push]
jobs:
  a: echo OK
YAML

shopt -s nullglob
files=( "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml )
file_count=${#files[@]}
checked=0
failed=0

for file in "${files[@]}"; do
  data="$(<"$file")"
  [[ "$data" == *fp-compiler* ]] || continue
  checked=$((checked + 1))
  if ! check_form "$data"; then
    relative=${file#"$ROOT/"}
    printf 'FPC-ТРИГЕР-FAIL %s: %s\n' "$relative" "$FORM_PROBLEM" >&2
    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
      printf '::error file=%s,title=FPC-тригер::%s\n' "$relative" "$FORM_PROBLEM" >&2
    fi
    failed=1
  fi
done

(( checked > 0 )) || bad 'не знайдено жодного FPC-workflow'
(( failed == 0 )) || exit 1
printf 'VERIFIED-FPC-TRIGGER-SHAPE-PASS workflows=%d fpc=%d fixtures=%d energy=NOT-MEASURED\n' \
  "$file_count" "$checked" "$CHECKS"
