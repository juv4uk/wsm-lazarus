#!/usr/bin/env bash
# G6.166 — подієвий бюджет і межі доказу D4/D5; лише Bash та базові утиліти.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/ir-wide-leqgeq.yml"
MACHINE="$ROOT/scripts/test-irwideleqgeq.sh"
[[ $# -lt 1 ]] || WORKFLOW="$1"
[[ $# -lt 2 ]] || MACHINE="$2"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { printf 'G6.166-ПОЛІТИКА-ВІДМОВА: %s\n' "$*" >&2; return 1; }
contains() { grep -Fq -- "$2" "$1"; }
line_is() { grep -Fqx -- "$2" "$1"; }
need_contains() { contains "$1" "$2" || { fail "$3"; return 1; }; }
need_line() { line_is "$1" "$2" || { fail "$3"; return 1; }; }

verify() {
  local workflow="$1" machine="$2"
  local events="$TMP/events.$$" native="$TMP/native.$$" oracle="$TMP/oracle.$$"
  [[ -r "$workflow" && -r "$machine" ]] || { fail "немає читабельного workflow або runner-а"; return 1; }
  sed -n '/^on:$/,/^permissions:$/p' "$workflow" >"$events"
  sed -n '/^  native-boundaries:$/,/^  oracle-parity:$/p' "$workflow" >"$native"
  sed -n '/^  oracle-parity:$/,$p' "$workflow" >"$oracle"

  for event in pull_request schedule workflow_dispatch; do
    need_line "$events" "  $event:" "втрачено подію $event" || return 1
  done
  if grep -Eq '^  push:' "$events"; then
    fail "push не повинен запускати цей важкий профіль"
    return 1
  fi
  [[ "$(grep -Ec '^  [a-z_]+:' "$events")" -eq 3 ]] || {
    fail "event matrix має містити тільки PR, schedule та manual"
    return 1
  }
  need_line "$events" "    - cron: '15 2 * * *'" "змінено щоденний native schedule" || return 1
  for path in \
    '.github/workflows/ir-wide-leqgeq.yml' \
    'scripts/test-irwideleqgeq-ci-policy.sh' \
    'scripts/**' 'src/**' 'external/sens' 'refs/fpc-toolchain.properties'; do
    need_line "$events" "      - '$path'" "PR path filter не охоплює $path" || return 1
  done
  if grep -Fq 'python3' "$workflow" || grep -Fq '.py' "$workflow"; then
    fail "workflow досі викликає Python або старий guard"
    return 1
  fi

  need_contains "$native" 'runs-on: ubuntu-24.04' "native runner змінено" || return 1
  need_contains "$native" 'bash ./scripts/fpc-restore.sh' "native job втратив pinned FPC" || return 1
  need_contains "$native" 'apt-get install -y --no-install-recommends binutils git' "native toolchain dependencies змінено" || return 1
  need_contains "$native" 'timeout 30s bash scripts/test-irwideleqgeq-ci-policy.sh' "Bash policy guard не запускається" || return 1
  need_contains "$native" 'bash -n scripts/test-irwideleqgeq.sh' "shell syntax gate втрачено" || return 1
  need_contains "$native" 'SENS_VERIFY_MODE: native-only' "native gate не оголошує обмежений режим" || return 1
  need_contains "$native" 'timeout 600s bash scripts/test-irwideleqgeq.sh' "реальний native ELF witness не запускається" || return 1
  for heavy in 'cargo build' 'rust-toolchain' 'install-zig' 'sens-oracle' 'SENS_ORACLE_BIN:'; do
    if contains "$native" "$heavy"; then
      fail "дорогий незалежний oracle потрапив у native job: $heavy"
      return 1
    fi
  done

  need_contains "$oracle" "if: github.event_name == 'pull_request' || github.event_name == 'workflow_dispatch'" "oracle має запускатися на PR і manual, але не на schedule" || return 1
  need_contains "$oracle" 'needs: native-boundaries' "oracle не залежить від native PASS" || return 1
  need_contains "$oracle" 'repository: juv4uk/sens' "втрачено незалежний SENS checkout" || return 1
  need_contains "$oracle" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' "змінено pinned SENS authority" || return 1
  need_contains "$oracle" 'dtolnay/rust-toolchain@1.99.0' "втрачено pinned Rust toolchain" || return 1
  need_contains "$oracle" './sens-oracle/.github/actions/install-zig' "втрачено pinned Zig installer" || return 1
  need_contains "$oracle" 'cargo build --locked -p sens-cli --bin sens' "втрачено незалежну збірку SENS" || return 1
  need_contains "$oracle" 'SENS_VERIFY_MODE: full' "oracle не запускається в режимі повної перевірки" || return 1
  need_contains "$oracle" 'SENS_ORACLE_BIN: ./sens-oracle/target/debug/sens' "oracle executable не передано в runner" || return 1
  need_contains "$oracle" 'timeout 900s bash scripts/test-irwideleqgeq.sh' "oracle не виконує повний D4/D5 runner" || return 1

  if grep -Fq 'python' "$machine" || grep -Eq '(^|[[:space:]])awk([[:space:];]|$)' "$machine"; then
    fail "native runner має бути без Python та AWK"
    return 1
  fi
  need_contains "$machine" 'MODE="${SENS_VERIFY_MODE:-full}"' "full має бути режимом за замовчуванням" || return 1
  need_contains "$machine" 'native-only)' "не визначено явний native-only режим" || return 1
  need_contains "$machine" 'test "$(git -C sens-oracle rev-parse HEAD)" = "$PIN"' "full не фіксує незалежний SENS SHA" || return 1
  need_contains "$machine" 'test "$PASS" -eq 16' "ослаблено 16 фізичних ELF випадків" || return 1
  need_contains "$machine" 'test "$ORACLE_COUNT" -eq 16' "ослаблено 16 незалежних parity випадків" || return 1
  need_contains "$machine" 'test "$ORACLE_COUNT" -eq 0' "native-only має явно не виконувати oracle" || return 1
  need_contains "$machine" 'test "$NEG" -eq 13' "ослаблено 13 негативних випадків" || return 1
  need_contains "$machine" 'cmp "$TMP/cases/$label.expected.sens" "$TMP/$label.actual.sens"' "втрачено byte-exact ELF stdout" || return 1
  need_contains "$machine" 'pinned-oracle=NOT-CHECKED' "native-only не позначає відсутність oracle перевірки" || return 1
  need_contains "$machine" 'energy=NOT-MEASURED' "неправдиво заявляється енергетичне вимірювання" || return 1
}

mutate() {
  local source="$1" target="$2" before="$3" after="$4" content changed
  content="$(cat "$source")"
  [[ "$content" == *"$before"* ]] || { fail "не знайдено основу мутації: $before"; return 1; }
  changed="${content/"$before"/"$after"}"
  [[ "$changed" != "$content" ]] || { fail "мутація не змінила вхід: $before"; return 1; }
  printf '%s\n' "$changed" >"$target"
}
reject_mutation() {
  local label="$1" workflow="$2" machine="$3"
  if verify "$workflow" "$machine" >"$TMP/mutation.out" 2>&1; then
    fail "пропущено негативну мутацію: $label"
    return 1
  fi
  return 0
}

verify "$WORKFLOW" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w1" '  workflow_dispatch:' $'  push:\n  workflow_dispatch:'
reject_mutation 'push trigger added' "$TMP/w1" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w2" '  pull_request:' ''
reject_mutation 'PR trigger removed' "$TMP/w2" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w3" '  schedule:' ''
reject_mutation 'night native trigger removed' "$TMP/w3" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w4" '  workflow_dispatch:' ''
reject_mutation 'manual trigger removed' "$TMP/w4" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w5" "    - cron: '15 2 * * *'" "    - cron: '* * * * *'"
reject_mutation 'schedule made minutely' "$TMP/w5" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w6" 'timeout 30s bash scripts/test-irwideleqgeq-ci-policy.sh' 'echo skipped'
reject_mutation 'Bash policy guard skipped' "$TMP/w6" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w7" 'bash -n scripts/test-irwideleqgeq.sh' 'echo syntax-skipped'
reject_mutation 'native syntax gate skipped' "$TMP/w7" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w8" 'SENS_VERIFY_MODE: native-only' 'SENS_VERIFY_MODE: full'
reject_mutation 'native job promoted to false full mode' "$TMP/w8" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w9" 'timeout 600s bash scripts/test-irwideleqgeq.sh' 'echo native-skipped'
reject_mutation 'native ELF witness skipped' "$TMP/w9" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w10" 'SENS_VERIFY_MODE: full' 'SENS_VERIFY_MODE: native-only'
reject_mutation 'oracle silently downgraded to native-only' "$TMP/w10" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w11" "if: github.event_name == 'pull_request' || github.event_name == 'workflow_dispatch'" 'if: always()'
reject_mutation 'oracle gate made unconditional' "$TMP/w11" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w12" 'needs: native-boundaries' 'needs: nothing'
reject_mutation 'oracle detached from native' "$TMP/w12" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w13" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' 'ref: main'
reject_mutation 'SENS pin replaced by moving ref' "$TMP/w13" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w14" 'cargo build --locked -p sens-cli --bin sens' 'true'
reject_mutation 'independent SENS build removed' "$TMP/w14" "$MACHINE"
mutate "$MACHINE" "$TMP/m15" 'test "$PASS" -eq 16' 'true'
reject_mutation 'native corpus count weakened' "$WORKFLOW" "$TMP/m15"
mutate "$MACHINE" "$TMP/m16" 'test "$ORACLE_COUNT" -eq 16' 'true'
reject_mutation 'oracle parity count weakened' "$WORKFLOW" "$TMP/m16"
mutate "$MACHINE" "$TMP/m17" 'test "$NEG" -eq 13' 'true'
reject_mutation 'negative corpus count weakened' "$WORKFLOW" "$TMP/m17"
mutate "$MACHINE" "$TMP/m18" 'for t in git fpc timeout mktemp cmp grep readelf objdump tail;do' 'for t in git fpc timeout mktemp cmp grep readelf objdump tail awk;do'
reject_mutation 'AWK dependency reintroduced' "$WORKFLOW" "$TMP/m18"
mutate "$MACHINE" "$TMP/m19" 'cmp "$TMP/cases/$label.expected.sens" "$TMP/$label.actual.sens"' 'true'
reject_mutation 'byte-exact witness removed' "$WORKFLOW" "$TMP/m19"

printf 'G6.166-ПОЛІТИКА-ГАРАЗД events=PR+schedule+manual schedule=native-only PR/manual=FPC+SENS oracle mutations=19 python=none awk=none energy=NOT-MEASURED\n'
