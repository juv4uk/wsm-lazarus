#!/usr/bin/env bash
# Перевіряє форму on: у всіх активних FPC-workflow без Python або YAML-парсера.
# GitHub Actions перевіряє повний синтаксис YAML до запуску job; цей гейт
# закриває саме вузьку граматику тригерів, яку читають інші Bash-гейти.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

check_form() {
  local text=$1 line in_on=0 on_count=0 child_count=0
  [[ "$text" == *fp-compiler* ]] || return 0

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == '"on":'* || "$line" == "'on':"* ]]; then
      return 1
    fi

    if [[ "$line" =~ ^on[[:space:]]*: ]]; then
      on_count=$((on_count + 1))
      [[ "$line" =~ ^on:[[:space:]]*(#.*)?$ ]] || return 1
      in_on=1
      continue
    fi

    if (( in_on )); then
      if [[ "$line" =~ ^[^[:space:]#] ]]; then
        in_on=0
      else
        [[ -z "${line//[[:space:]]/}" || "$line" =~ ^[[:space:]]*# ]] && continue
        if [[ "${line:0:2}" == "  " && "${line:2:1}" != " " ]]; then
          [[ "$line" =~ ^\ \ [A-Za-z_][A-Za-z_0-9]*: ]] || return 1
          child_count=$((child_count + 1))
        fi
      fi
    fi
  done <<< "$text"

  [[ "$on_count" -eq 1 && "$child_count" -gt 0 ]]
}

fixture() {
  local label=$1 expected=$2 data actual
  data="$(cat)"
  if check_form "$data"; then actual=pass; else actual=fail; fi
  if [[ "$actual" != "$expected" ]]; then
    printf 'FPC-ТРИГЕР-ТЕСТ-ПОМИЛКА %s expected=%s actual=%s\n' "$label" "$expected" "$actual" >&2
    return 1
  fi
  printf 'FPC-ТРИГЕР-ТЕСТ-OK %s\n' "$label"
}

fixture правильний-ручний pass <<'YAML'
on:
  workflow_dispatch:
jobs:
  a:
    run: fp-compiler
YAML

fixture правильний-push pass <<'YAML'
on:
  push:
    branches: [main]
jobs:
  a:
    run: fp-compiler
YAML

fixture коментар pass <<'YAML'
# on: [push]
on:
  schedule:
    - cron: "5 3 * * *"
jobs:
  a:
    run: fp-compiler
YAML

fixture короткий-список fail <<'YAML'
on: [push, pull_request]
jobs:
  a:
    run: fp-compiler
YAML

fixture коротка-мапа fail <<'YAML'
on: {push: {}}
jobs:
  a:
    run: fp-compiler
YAML

fixture закавичений-ключ fail <<'YAML'
"on":
  push:
jobs:
  a:
    run: fp-compiler
YAML

fixture список-на-новому-рядку fail <<'YAML'
on:
  - push
jobs:
  a:
    run: fp-compiler
YAML

fixture порожній-список fail <<'YAML'
on:
jobs:
  a:
    run: fp-compiler
YAML

fixture пробіл-перед-двокрапкою fail <<'YAML'
on :
  push:
jobs:
  a:
    run: fp-compiler
YAML

fixture без-on fail <<'YAML'
jobs:
  a:
    run: fp-compiler
YAML

fixture легкий-workflow pass <<'YAML'
on: [push]
jobs:
  a:
    run: echo OK
YAML

checked=0
failed=0
for file in .github/workflows/*.yml .github/workflows/*.yaml; do
  [[ -e "$file" ]] || continue
  data="$(<"$file")"
  [[ "$data" == *fp-compiler* ]] || continue
  checked=$((checked + 1))
  if ! check_form "$data"; then
    printf 'FPC-ТРИГЕР-FAIL %s: unsupported on: form\n' "$file" >&2
    failed=$((failed + 1))
  fi
done

if (( failed > 0 )); then
  printf 'VERIFIED-FPC-TRIGGER-SHAPE-FAIL checked=%s failed=%s\n' "$checked" "$failed" >&2
  exit 1
fi
if (( checked == 0 )); then
  echo 'FPC-ТРИГЕР-БЛОК: не знайдено жодного FPC-workflow' >&2
  exit 1
fi
printf 'VERIFIED-FPC-TRIGGER-SHAPE-PASS workflows=%s fixtures=11 runtime=Bash\n' "$checked"
