#!/usr/bin/env bash
# G6.169 — fail-closed подієва політика; лише Bash + базові POSIX-утиліти.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/irwide-numberp.yml"
MACHINE="$ROOT/scripts/test-irwidenumberp.sh"
[[ $# -lt 1 ]] || WORKFLOW="$1"
[[ $# -lt 2 ]] || MACHINE="$2"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { printf 'G6.169-ПОЛІТИКА-ВІДМОВА: %s\n' "$*" >&2; return 1; }
contains() { grep -Fq -- "$2" "$1"; }
line_is() { grep -Fqx -- "$2" "$1"; }

verify() {
  local workflow="$1" machine="$2"
  local events="$TMP/events.$$" native="$TMP/native.$$" oracle="$TMP/oracle.$$"
  [[ -r "$workflow" && -r "$machine" ]] || fail "немає читабельного workflow або native-тесту"
  sed -n '/^on:$/,/^permissions:$/p' "$workflow" >"$events"
  sed -n '/^  native:$/,/^  oracle:$/p' "$workflow" >"$native"
  sed -n '/^  oracle:$/,$p' "$workflow" >"$oracle"

  line_is "$events" '  pull_request:' || fail "втрачено PR-тригер"
  line_is "$events" '  schedule:' || fail "втрачено нічний тригер"
  line_is "$events" '  workflow_dispatch:' || fail "втрачено ручний тригер"
  if grep -Eq '^  push:' "$events"; then fail "важкий workflow не повинен запускатися на кожний push"; fi
  line_is "$events" "    - cron: '20 3 * * *'" || fail "змінено нічний графік"
  line_is "$events" "      - 'scripts/test-irwide-numberp-ci-policy.sh'" || fail "PR не охоплює policy guard"
  line_is "$events" "      - 'scripts/test-irwidenumberp.sh'" || fail "PR не охоплює native witness"
  line_is "$events" "      - 'scripts/sync-authority.sh'" || fail "PR не охоплює синхронізацію authority"
  if grep -Eq 'python3|\\.py' "$workflow"; then fail "workflow досі викликає Python або старий Python guard"; fi

  contains "$native" 'runs-on: ubuntu-24.04' || fail "native job змінив runner"
  contains "$native" 'bash ./scripts/fpc-restore.sh' || fail "native job втратив pinned FPC"
  contains "$native" 'apt-get install -y --no-install-recommends binutils git' || fail "native job втратив binutils/git"
  contains "$native" 'timeout 12s bash scripts/test-irwide-numberp-ci-policy.sh' || fail "не запускається Bash policy guard"
  contains "$native" 'timeout 480s bash ./scripts/test-irwidenumberp.sh' || fail "втрачено реальні FPC/ELF свідки"
  for heavy in 'cargo build' 'rust-toolchain' 'install-zig' 'sens-oracle'; do
    if contains "$native" "$heavy"; then fail "дорогий незалежний oracle потрапив у швидкий native job: $heavy"; fi
  done

  contains "$oracle" "if: github.event_name == 'pull_request' || github.event_name == 'workflow_dispatch'" || fail "дорогий oracle дозволено не на PR/manual"
  contains "$oracle" 'needs: native' || fail "oracle не залежить від успішного native"
  contains "$oracle" 'repository: juv4uk/sens' || fail "втрачено незалежний SENS checkout"
  contains "$oracle" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' || fail "змінено pinned SENS authority"
  contains "$oracle" 'dtolnay/rust-toolchain@1.99.0' || fail "втрачено pinned Rust toolchain"
  contains "$oracle" './sens-oracle/.github/actions/install-zig' || fail "втрачено pinned Zig installer"
  contains "$oracle" 'cargo build --locked -p sens-cli --bin sens' || fail "втрачено незалежну збірку SENS"
  contains "$oracle" "REQUIRE_SENS_ORACLE: '1'" || fail "oracle може непомітно пропускатися"
  contains "$oracle" 'timeout 480s bash ./scripts/test-irwidenumberp.sh' || fail "oracle не звіряє повний фізичний корпус"

  contains "$machine" 'energy=NOT-MEASURED' || fail "неправдиво заявляється енергетичне вимірювання"
  contains "$machine" 'test "$PASS" -eq 17' || fail "ослаблено кількість позитивних ELF"
  contains "$machine" 'test "$NEG" -eq 22' || fail "ослаблено кількість негативних ELF"
  contains "$machine" 'cmp "$TMP/$tag.expected.oracle" "$TMP/$tag.oracle"' || fail "втрачено byte-exact oracle parity"
}
mutate() {
  local source="$1" target="$2" before="$3" after="$4" content changed
  content="$(cat "$source")"
  [[ "$content" == *"$before"* ]] || fail "не знайдено основу негативної мутації: $before"
  changed="${content/"$before"/"$after"}"
  [[ "$changed" != "$content" ]] || fail "мутація не змінила вхід: $before"
  printf '%s\n' "$changed" >"$target"
}
reject_mutation() {
  local label="$1" workflow="$2" machine="$3"
  if verify "$workflow" "$machine" >"$TMP/mutation.out" 2>&1; then fail "пропущено негативну мутацію: $label"; fi
}

verify "$WORKFLOW" "$MACHINE"
GUARD="    if: github.event_name == 'pull_request' || github.event_name == 'workflow_dispatch'"
mutate "$WORKFLOW" "$TMP/w1" "$GUARD" "    if: github.event_name != 'push'"
reject_mutation 'oracle event guard weakened' "$TMP/w1" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w2" "$GUARD" ''
reject_mutation 'oracle event guard removed' "$TMP/w2" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w3" '    needs: native' '    needs: nothing'
reject_mutation 'oracle detached from native' "$TMP/w3" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w4" '  workflow_dispatch:' '  push:'
reject_mutation 'manual trigger removed' "$TMP/w4" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w5" '  pull_request:' '  push:'
reject_mutation 'PR trigger removed' "$TMP/w5" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w6" "    - cron: '20 3 * * *'" "    - cron: '0 * * * *'"
reject_mutation 'night schedule changed' "$TMP/w6" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w7" 'run: timeout 12s bash scripts/test-irwide-numberp-ci-policy.sh' 'run: echo skipped'
reject_mutation 'policy guard skipped' "$TMP/w7" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w8" 'run: timeout 480s bash ./scripts/test-irwidenumberp.sh' 'run: echo skipped'
reject_mutation 'native witness skipped' "$TMP/w8" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w9" "REQUIRE_SENS_ORACLE: '1'" "REQUIRE_SENS_ORACLE: '0'"
reject_mutation 'oracle made optional' "$TMP/w9" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w10" 'cargo build --locked -p sens-cli --bin sens' 'true'
reject_mutation 'independent SENS build removed' "$TMP/w10" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w11" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' 'ref: main'
reject_mutation 'SENS pin replaced by moving branch' "$TMP/w11" "$MACHINE"
mutate "$MACHINE" "$TMP/m12" 'test "$NEG" -eq 22' 'true'
reject_mutation 'negative corpus count weakened' "$WORKFLOW" "$TMP/m12"
mutate "$MACHINE" "$TMP/m13" 'test "$PASS" -eq 17' 'true'
reject_mutation 'positive corpus count weakened' "$WORKFLOW" "$TMP/m13"

printf 'G6.169-ПОЛІТИКА-ГАРАЗД події=3 нічний=FPC PR=FPC+oracle ручний=FPC+oracle негативні-мутації=13 енергія=НЕ-ВИМІРЯНО\n'
