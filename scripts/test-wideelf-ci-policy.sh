#!/usr/bin/env bash
# G6.151 — fail-closed policy for FPC O1/O2 plus independent pinned SENS.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/wideelf-vidtvoriuvanist.yml"
RUNNER="$ROOT/scripts/test-wideelf-vidtvoriuvanist.sh"
[[ $# -lt 1 ]] || WORKFLOW="$1"
[[ $# -lt 2 ]] || RUNNER="$2"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { printf 'CI-ВАГА-ВІДМОВА: %s\n' "$*" >&2; return 1; }
has() { grep -Fq -- "$2" "$1"; }
line() { grep -Fqx -- "$2" "$1"; }
need_has() { has "$1" "$2" || { fail "$3"; return 1; }; }
need_line() { line "$1" "$2" || { fail "$3"; return 1; }; }

verify() {
  local workflow="$1" runner="$2"
  local events="$TMP/events.$$" native="$TMP/native.$$" oracle="$TMP/oracle.$$"
  [[ -r "$workflow" && -r "$runner" ]] || { fail "немає workflow або ELF runner"; return 1; }
  sed -n '/^on:$/,/^permissions:$/p' "$workflow" | sed '$d' >"$events"
  sed -n '/^  native:$/,/^  oracle:$/p' "$workflow" >"$native"
  sed -n '/^  oracle:$/,$p' "$workflow" >"$oracle"
  for event in pull_request schedule workflow_dispatch; do
    need_line "$events" "  $event:" "втрачено подію $event" || return 1
  done
  if grep -Eq '^  push:' "$events"; then fail "push-тригер заборонений"; return 1; fi
  [[ "$(grep -Ec '^  [a-z_]+:' "$events")" -eq 3 ]] || { fail "event matrix має бути PR+schedule+manual"; return 1; }
  need_line "$events" "    - cron: '30 2 * * *'" "змінено нічний schedule" || return 1
  for path in \
    '.github/workflows/wideelf-vidtvoriuvanist.yml' \
    'scripts/test-wideelf-ci-policy.sh' \
    'scripts/test-wideelf-vidtvoriuvanist.sh' \
    'scripts/**' 'src/**' 'external/sens' 'refs/fpc-toolchain.properties'; do
    need_line "$events" "      - '$path'" "PR path filter не охоплює $path" || return 1
  done
  if grep -Fq 'python3' "$workflow" || grep -Fq '.py' "$workflow"; then fail "workflow досі викликає Python"; return 1; fi
  need_has "$native" 'runs-on: ubuntu-24.04' "native runner змінено" || return 1
  if grep -Eq '^    if:' "$native"; then fail "native job не може тихо пропускатися"; return 1; fi
  need_has "$native" 'bash ./scripts/fpc-restore.sh' "native job втратив pinned FPC" || return 1
  need_has "$native" 'apt-get install -y --no-install-recommends binutils git' "змінено native dependencies" || return 1
  need_has "$native" 'timeout 15s bash scripts/test-wideelf-ci-policy.sh' "Bash guard не запускається" || return 1
  need_has "$native" 'timeout 800s bash ./scripts/test-wideelf-vidtvoriuvanist.sh' "втрачено 44 FPC ELF" || return 1
  for heavy in 'rust-toolchain@' 'install-zig' 'cargo build --locked' 'sens-oracle'; do
    if has "$native" "$heavy"; then fail "дорогий oracle потрапив у native: $heavy"; return 1; fi
  done
  need_has "$oracle" "if: github.event_name != 'schedule'" "oracle має бути PR/manual, не schedule" || return 1
  need_has "$oracle" 'repository: juv4uk/sens' "втрачено незалежний SENS checkout" || return 1
  need_has "$oracle" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' "змінено pinned SENS" || return 1
  need_has "$oracle" 'dtolnay/rust-toolchain@1.99.0' "втрачено pinned Rust" || return 1
  need_has "$oracle" './sens-oracle/.github/actions/install-zig' "втрачено pinned Zig" || return 1
  need_has "$oracle" 'cargo build --locked -p sens-cli --bin sens' "втрачено SENS CLI build" || return 1
  need_has "$oracle" "REQUIRE_SENS_ORACLE: '1'" "oracle може непомітно пропускатися" || return 1
  need_has "$oracle" 'SENS_ORACLE_BIN: ${{ github.workspace }}/sens-oracle/target/debug/sens' "oracle binary не передано" || return 1
  need_has "$oracle" 'timeout 800s bash ./scripts/test-wideelf-vidtvoriuvanist.sh' "oracle parity test прибрано" || return 1
  if grep -Fq 'python' "$runner" || grep -Eq '(^|[[:space:]])awk([[:space:];]|$)' "$runner"; then
    fail "ELF runner має бути без Python/AWK"; return 1
  fi
  need_has "$runner" 'test "$COUNT" -eq 22' "ослаблено 22 physical cases" || return 1
  need_has "$runner" 'test "$MATCH" -eq 22' "ослаблено 22 oracle matches" || return 1
  need_has "$runner" 'cmp "$TMP/result.sens" "$TMP/fixtures/$label.expected.sens"' "втрачено byte-exact stdout" || return 1
  need_has "$runner" 'energy=NOT-MEASURED' "неправдиво заявляється енергетичний вимір" || return 1
}
mutate() {
  local source="$1" target="$2" before="$3" after="$4" content changed
  content="$(cat "$source")"
  [[ "$content" == *"$before"* ]] || { fail "немає основи мутації: $before"; return 1; }
  changed="${content/"$before"/"$after"}"
  [[ "$changed" != "$content" ]] || { fail "мутація не змінила файл: $before"; return 1; }
  printf '%s\n' "$changed" >"$target"
}
reject() {
  local name="$1" workflow="$2" runner="$3"
  if verify "$workflow" "$runner" >"$TMP/mutation.out" 2>&1; then fail "пропущено негативну мутацію: $name"; return 1; fi
  return 0
}
verify "$WORKFLOW" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w1" "    - cron: '30 2 * * *'" "    - cron: '0 3 * * *'"
reject 'night schedule changed' "$TMP/w1" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w2" "    if: github.event_name != 'schedule'" "    if: github.event_name == 'workflow_dispatch'"
reject 'oracle hidden from PR' "$TMP/w2" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w3" "    if: github.event_name != 'schedule'" ''
reject 'Rust/Zig enabled on schedule' "$TMP/w3" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w4" '  workflow_dispatch:' $'  push:\n  workflow_dispatch:'
reject 'push trigger added' "$TMP/w4" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w5" '  pull_request:' '  xpull_request:'
reject 'PR trigger removed' "$TMP/w5" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w6" "REQUIRE_SENS_ORACLE: '1'" "REQUIRE_SENS_ORACLE: '0'"
reject 'oracle made optional' "$TMP/w6" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w7" '  native:' $'  native:\n    # cargo build --locked'
reject 'heavy Rust inserted in native' "$TMP/w7" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w8" 'timeout 15s bash scripts/test-wideelf-ci-policy.sh' 'echo policy-skipped'
reject 'policy guard skipped' "$TMP/w8" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w9" 'timeout 800s bash ./scripts/test-wideelf-vidtvoriuvanist.sh' 'echo native-skipped'
reject 'native ELF witness skipped' "$TMP/w9" "$RUNNER"
mutate "$WORKFLOW" "$TMP/w10" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' 'ref: main'
reject 'moving SENS ref' "$TMP/w10" "$RUNNER"
mutate "$RUNNER" "$TMP/r11" 'test "$COUNT" -eq 22' 'true'
reject 'physical corpus count weakened' "$WORKFLOW" "$TMP/r11"
mutate "$RUNNER" "$TMP/r12" 'test "$MATCH" -eq 22' 'true'
reject 'oracle count weakened' "$WORKFLOW" "$TMP/r12"
mutate "$RUNNER" "$TMP/r13" 'cmp "$TMP/result.sens" "$TMP/fixtures/$label.expected.sens"' 'true'
reject 'byte-exact witness removed' "$WORKFLOW" "$TMP/r13"
mutate "$RUNNER" "$TMP/r14" 'for bin in timeout fpc git cmp readelf mktemp grep wc; do' 'for bin in timeout fpc git cmp readelf mktemp grep wc awk; do'
reject 'AWK reintroduced' "$WORKFLOW" "$TMP/r14"
mutate "$RUNNER" "$TMP/r15" 'energy=NOT-MEASURED' 'energy=MEASURED'
reject 'energy status made dishonest' "$WORKFLOW" "$TMP/r15"
printf 'CI-ВАГА-ГАРАЗД PR=native+oracle schedule=native-only manual=native+oracle push=forbidden mutations=15 python=none awk=none energy=NOT-MEASURED\n'
