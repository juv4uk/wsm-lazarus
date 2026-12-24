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
need_contains() { contains "$1" "$2" || { fail "$3"; return 1; }; }
need_line() { line_is "$1" "$2" || { fail "$3"; return 1; }; }

verify() {
  local workflow="$1" machine="$2"
  local events="$TMP/events.$$" native="$TMP/native.$$" oracle="$TMP/oracle.$$"
  [[ -r "$workflow" && -r "$machine" ]] || { fail "немає читабельного workflow або native-тесту"; return 1; }
  sed -n '/^on:$/,/^permissions:$/p' "$workflow" >"$events"
  sed -n '/^  native:$/,/^  oracle:$/p' "$workflow" >"$native"
  sed -n '/^  oracle:$/,$p' "$workflow" >"$oracle"

  need_line "$events" '  pull_request:' "втрачено PR-тригер" || return 1
  need_line "$events" '  schedule:' "втрачено нічний тригер" || return 1
  need_line "$events" '  workflow_dispatch:' "втрачено ручний тригер" || return 1
  if grep -Eq '^  push:' "$events"; then fail "важкий workflow не повинен запускатися на кожний push"; return 1; fi
  need_line "$events" "    - cron: '20 3 * * *'" "змінено нічний графік" || return 1
  for path in \
    '.github/workflows/irwide-numberp.yml' \
    'scripts/test-irwide-numberp-ci-policy.sh' \
    'scripts/**' 'src/**' 'external/sens' 'refs/fpc-toolchain.properties'; do
    need_line "$events" "      - '$path'" "PR не охоплює $path" || return 1
  done
  if grep -Fq 'python3' "$workflow" || grep -Fq '.py' "$workflow"; then
    fail "workflow досі викликає Python або старий Python guard"
    return 1
  fi

  need_contains "$native" 'runs-on: ubuntu-24.04' "native job змінив runner" || return 1
  need_contains "$native" 'bash ./scripts/fpc-restore.sh' "native job втратив pinned FPC" || return 1
  need_contains "$native" 'apt-get install -y --no-install-recommends binutils git' "native job втратив binutils/git" || return 1
  need_contains "$native" 'timeout 12s bash scripts/test-irwide-numberp-ci-policy.sh' "не запускається Bash policy guard" || return 1
  need_contains "$native" 'timeout 480s bash ./scripts/test-irwidenumberp.sh' "втрачено реальні FPC/ELF свідки" || return 1
  for heavy in 'cargo build' 'rust-toolchain' 'install-zig' 'sens-oracle'; do
    if contains "$native" "$heavy"; then fail "дорогий незалежний oracle потрапив у швидкий native job: $heavy"; return 1; fi
  done

  need_contains "$oracle" "if: github.event_name == 'pull_request' || github.event_name == 'workflow_dispatch'" "дорогий oracle дозволено не на PR/manual" || return 1
  need_contains "$oracle" 'needs: native' "oracle не залежить від успішного native" || return 1
  need_contains "$oracle" 'repository: juv4uk/sens' "втрачено незалежний SENS checkout" || return 1
  need_contains "$oracle" 'ref: 15f49791ee6b84021e07101ec0629f9ecf324308' "змінено pinned SENS authority" || return 1
  need_contains "$oracle" 'dtolnay/rust-toolchain@1.99.0' "втрачено pinned Rust toolchain" || return 1
  need_contains "$oracle" './sens-oracle/.github/actions/install-zig' "втрачено pinned Zig installer" || return 1
  need_contains "$oracle" 'cargo build --locked -p sens-cli --bin sens' "втрачено незалежну збірку SENS" || return 1
  need_contains "$oracle" "REQUIRE_SENS_ORACLE: '1'" "oracle може непомітно пропускатися" || return 1
  need_contains "$oracle" 'timeout 480s bash ./scripts/test-irwidenumberp.sh' "oracle не звіряє повний фізичний корпус" || return 1

  need_contains "$machine" 'energy=NOT-MEASURED' "неправдиво заявляється енергетичне вимірювання" || return 1
  need_contains "$machine" 'test "$PASS" -eq 17' "ослаблено кількість позитивних ELF" || return 1
  need_contains "$machine" 'test "$NEG" -eq 22' "ослаблено кількість негативних ELF" || return 1
  need_contains "$machine" 'cmp "$TMP/$tag.expected.oracle" "$TMP/$tag.oracle"' "втрачено byte-exact oracle parity" || return 1
}
mutate() {
  local source="$1" target="$2" before="$3" after="$4" content changed
  content="$(cat "$source")"
  [[ "$content" == *"$before"* ]] || { fail "не знайдено основу негативної мутації: $before"; return 1; }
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
mutate "$WORKFLOW" "$TMP/w11" 'ref: 15f49791ee6b84021e07101ec0629f9ecf324308' 'ref: main'
reject_mutation 'SENS pin replaced by moving branch' "$TMP/w11" "$MACHINE"
mutate "$MACHINE" "$TMP/m12" 'test "$NEG" -eq 22' 'true'
reject_mutation 'negative corpus count weakened' "$WORKFLOW" "$TMP/m12"
mutate "$MACHINE" "$TMP/m13" 'test "$PASS" -eq 17' 'true'
reject_mutation 'positive corpus count weakened' "$WORKFLOW" "$TMP/m13"

printf 'G6.169-ПОЛІТИКА-ГАРАЗД події=3 нічний=FPC PR=FPC+oracle ручний=FPC+oracle негативні-мутації=13 енергія=НЕ-ВИМІРЯНО\n'
