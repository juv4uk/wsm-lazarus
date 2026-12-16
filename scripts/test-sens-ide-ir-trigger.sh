#!/usr/bin/env bash
# G8.4 — fail-closed host-policy guard for the Lazarus IDEIntf/WideIR workflow.
# Bash only: no Python, AWK, YAML package, or SENS semantic interpretation.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/sens-ide-ir-tree.yml"

fail() {
  printf 'ІДЕ-CI-ВІДМОВА: %s\n' "$*" >&2
  return 1
}

has() {
  [[ "$1" == *"$2"* ]]
}

occurrences() {
  local rest="$1" needle="$2" count=0
  [[ -n "$needle" ]] || { printf '0'; return; }
  while [[ "$rest" == *"$needle"* ]]; do
    rest="${rest#*"$needle"}"
    count=$((count + 1))
  done
  printf '%d' "$count"
}

check_policy() {
  local source="$1"
  local line in_on=0 events="" on_count=0
  local preflight='run: bash scripts/test-sens-ide-ir-trigger.sh'
  local install='timeout 240s sudo apt-get update'

  [[ "$(occurrences "$source" $'\non:\n')" -eq 1 ]] ||
    { fail 'очікується один top-level on:'; return 1; }

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == 'on:' ]]; then
      on_count=$((on_count + 1))
      in_on=1
      continue
    fi
    if (( in_on )) && [[ "$line" =~ ^[^[:space:]#] ]]; then
      in_on=0
    fi
    if (( in_on )) && [[ "$line" =~ ^\ \ ([a-z_]+):[[:space:]]*$ ]]; then
      events+=" ${BASH_REMATCH[1]}"
    fi
  done <<< "$source"

  [[ "$on_count" -eq 1 ]] ||
    { fail 'неоднозначний on: блок'; return 1; }
  [[ "$events" == ' schedule workflow_dispatch' ]] ||
    { fail "очікуються лише schedule та workflow_dispatch; отримано:${events:- порожньо}"; return 1; }

  has "$source" "    - cron: '37 2 * * *'" ||
    { fail 'змінено задокументований добовий розклад'; return 1; }
  has "$source" 'runs-on: ubuntu-24.04' ||
    { fail 'runner має залишатися ubuntu-24.04'; return 1; }
  has "$source" 
    { fail 'зник 35-хвилинний ліміт IDE job'; return 1; }

  has "$source" "$preflight" ||
    { fail 'відсутній дешевий Bash policy guard'; return 1; }
  has "$source" "$install" ||
    { fail 'відсутня bounded apt preflight'; return 1; }
  [[ "$source" == *"$preflight"*"$install"* ]] ||
    { fail 'policy guard мусить виконуватися до apt install'; return 1; }

  has "$source" 'sudo apt-get install -y fp-compiler fp-units-fcl lcl-gtk2-3.0 lcl-utils-3.0 lazarus-src-3.0 xvfb xauth binutils git' ||
    { fail 'втрачено FPC/Lazarus/GTK2/Xvfb prerequisites'; return 1; }
  has "$source" 'fpc -iV' ||
    { fail 'втрачено перевірку версії FPC'; return 1; }
  has "$source" 'lazbuild --version' ||
    { fail 'втрачено перевірку Lazarus'; return 1; }
  has "$source" 'timeout 240s bash scripts/sync-authority.sh' ||
    { fail 'втрачено синхронізацію pinned SENS Contract 12.0'; return 1; }
  has "$source" 'bash -n scripts/test-sens-ide-compile.sh' ||
    { fail 'втрачено перевірку синтаксису native IDE test'; return 1; }
  has "$source" 'timeout 1600s bash scripts/test-sens-ide-compile.sh' ||
    { fail 'втрачено реальний IDEIntf/LCL та ELF тест'; return 1; }
  has "$source" '      - name: Отримати pinned SENS Contract 12.0' ||
    { fail 'втрачено окремий крок provenance pinned SENS'; return 1; }
  has "$source" 'xvfb' ||
    { fail 'втрачено headless display'; return 1; }
  has "$source" 'lcl-gtk2-3.0' ||
    { fail 'втрачено GTK2 LCL'; return 1; }
  ! has "$source" 'python3' ||
    { fail 'Python повернувся у workflow'; return 1; }
  ! has "$source" 'awk' ||
    { fail 'AWK повернувся у workflow'; return 1; }
  return 0
}

expect_rejected() {
  local label="$1" before="$2" after="$3" candidate
  candidate="${ORIGINAL/"$before"/"$after"}"
  [[ "$candidate" != "$ORIGINAL" ]] ||
    { fail "негативна мутація не застосувалася: $label"; return 1; }
  if check_policy "$candidate" >/dev/null 2>&1; then
    fail "негативна мутація пройшла: $label"
    return 1
  fi
  CHECKS=$((CHECKS + 1))
  printf 'ІДЕ-CI-МУТАЦІЯ-ВІДХИЛЕНА %s\n' "$label"
}

ORIGINAL="$(<"$WORKFLOW")"
check_policy "$ORIGINAL"

CHECKS=0
expect_rejected 'повернули-push' $'on:\n  schedule:' $'on:\n  push:\n  schedule:'
expect_rejected 'прибрали-schedule' '  schedule:' '  xschedule:'
expect_rejected 'прибрали-manual' '  workflow_dispatch:' '  xworkflow_dispatch:'
expect_rejected 'прибрали-policy-guard' 'run: bash scripts/test-sens-ide-ir-trigger.sh' 'run: echo SKIPPED'
expect_rejected 'прибрали-apt-preflight' 'timeout 240s sudo apt-get update' 'echo apt-skipped'
expect_rejected 'прибрали-Lazarus' 'lazbuild --version' 'echo NO-LAZARUS'
expect_rejected 'прибрали-FPC' 'fpc -iV' 'echo NO-FPC'
expect_rejected 'прибрали-pinned-authority' 'timeout 240s bash scripts/sync-authority.sh' 'echo NO-PIN'
expect_rejected 'прибрали-ELF-IDE-свідок' 'timeout 1600s bash scripts/test-sens-ide-compile.sh' 'echo NOT-TESTED'
expect_rejected 'послабили-timeout' 'timeout-minutes: 35' 'timeout-minutes: 350'

printf 'ІДЕ-CI-ПОЛІТИКА-PASS events=schedule+manual push=forbidden negative=%d native-IDE=retained python=0 awk=0 energy=NOT-MEASURED\n' "$CHECKS"
timeout-minutes: 35\n' ||
    { fail 'зник 35-хвилинний ліміт IDE job'; return 1; }

  has "$source" "$preflight" ||
    { fail 'відсутній дешевий Bash policy guard'; return 1; }
  has "$source" "$install" ||
    { fail 'відсутня bounded apt preflight'; return 1; }
  [[ "$source" == *"$preflight"*"$install"* ]] ||
    { fail 'policy guard мусить виконуватися до apt install'; return 1; }

  has "$source" 'sudo apt-get install -y fp-compiler fp-units-fcl lcl-gtk2-3.0 lcl-utils-3.0 lazarus-src-3.0 xvfb xauth binutils git' ||
    { fail 'втрачено FPC/Lazarus/GTK2/Xvfb prerequisites'; return 1; }
  has "$source" 'fpc -iV' ||
    { fail 'втрачено перевірку версії FPC'; return 1; }
  has "$source" 'lazbuild --version' ||
    { fail 'втрачено перевірку Lazarus'; return 1; }
  has "$source" 'timeout 240s bash scripts/sync-authority.sh' ||
    { fail 'втрачено синхронізацію pinned SENS Contract 12.0'; return 1; }
  has "$source" 'bash -n scripts/test-sens-ide-compile.sh' ||
    { fail 'втрачено перевірку синтаксису native IDE test'; return 1; }
  has "$source" 'timeout 1600s bash scripts/test-sens-ide-compile.sh' ||
    { fail 'втрачено реальний IDEIntf/LCL та ELF тест'; return 1; }
  has "$source" '      - name: Отримати pinned SENS Contract 12.0' ||
    { fail 'втрачено окремий крок provenance pinned SENS'; return 1; }
  has "$source" 'xvfb' ||
    { fail 'втрачено headless display'; return 1; }
  has "$source" 'lcl-gtk2-3.0' ||
    { fail 'втрачено GTK2 LCL'; return 1; }
  ! has "$source" 'python3' ||
    { fail 'Python повернувся у workflow'; return 1; }
  ! has "$source" 'awk' ||
    { fail 'AWK повернувся у workflow'; return 1; }
  return 0
}

expect_rejected() {
  local label="$1" before="$2" after="$3" candidate
  candidate="${ORIGINAL/"$before"/"$after"}"
  [[ "$candidate" != "$ORIGINAL" ]] ||
    { fail "негативна мутація не застосувалася: $label"; return 1; }
  if check_policy "$candidate" >/dev/null 2>&1; then
    fail "негативна мутація пройшла: $label"
    return 1
  fi
  CHECKS=$((CHECKS + 1))
  printf 'ІДЕ-CI-МУТАЦІЯ-ВІДХИЛЕНА %s\n' "$label"
}

ORIGINAL="$(<"$WORKFLOW")"
check_policy "$ORIGINAL"

CHECKS=0
expect_rejected 'повернули-push' $'on:\n  schedule:' $'on:\n  push:\n  schedule:'
expect_rejected 'прибрали-schedule' '  schedule:' '  xschedule:'
expect_rejected 'прибрали-manual' '  workflow_dispatch:' '  xworkflow_dispatch:'
expect_rejected 'прибрали-policy-guard' 'run: bash scripts/test-sens-ide-ir-trigger.sh' 'run: echo SKIPPED'
expect_rejected 'прибрали-apt-preflight' 'timeout 240s sudo apt-get update' 'echo apt-skipped'
expect_rejected 'прибрали-Lazarus' 'lazbuild --version' 'echo NO-LAZARUS'
expect_rejected 'прибрали-FPC' 'fpc -iV' 'echo NO-FPC'
expect_rejected 'прибрали-pinned-authority' 'timeout 240s bash scripts/sync-authority.sh' 'echo NO-PIN'
expect_rejected 'прибрали-ELF-IDE-свідок' 'timeout 1600s bash scripts/test-sens-ide-compile.sh' 'echo NOT-TESTED'
expect_rejected 'послабили-timeout' 'timeout-minutes: 35' 'timeout-minutes: 350'

printf 'ІДЕ-CI-ПОЛІТИКА-PASS events=schedule+manual push=forbidden negative=%d native-IDE=retained python=0 awk=0 energy=NOT-MEASURED\n' "$CHECKS"
