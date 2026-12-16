#!/usr/bin/env bash
# G6.170 — перевірка event/job matrix та фізичного ELF witness без Python.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/elf-d12-add-adaptive.yml"
MACHINE="$ROOT/scripts/test-elfd12addpotikadaptive.sh"
[[ $# -lt 1 ]] || WORKFLOW="$1"
[[ $# -lt 2 ]] || MACHINE="$2"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { printf 'G6.170-ПОЛІТИКА-ВІДМОВА: %s\n' "$*" >&2; return 1; }
contains() { grep -Fq -- "$2" "$1"; }
line_is() { grep -Fqx -- "$2" "$1"; }
need_contains() { contains "$1" "$2" || { fail "$3"; return 1; }; }
need_line() { line_is "$1" "$2" || { fail "$3"; return 1; }; }

verify() {
  local workflow="$1" machine="$2"
  local events="$TMP/events.$$" native="$TMP/native.$$" oracle="$TMP/oracle.$$"
  [[ -r "$workflow" && -r "$machine" ]] || { fail "немає читабельного workflow або native witness"; return 1; }
  sed -n '/^on:$/,/^permissions:$/p' "$workflow" >"$events"
  sed -n '/^  native:$/,/^  oracle:$/p' "$workflow" >"$native"
  sed -n '/^  oracle:$/,$p' "$workflow" >"$oracle"

  need_line "$events" '  pull_request:' "втрачено PR trigger" || return 1
  need_line "$events" '  workflow_dispatch:' "втрачено manual oracle trigger" || return 1
  if grep -Eq '^  (push|schedule):' "$events"; then fail "заборонено push/schedule для цього дорогого профілю"; return 1; fi
  test "$(grep -Ec '^  [a-z_]+:' "$events")" -eq 2 || { fail "event matrix має містити лише PR і manual"; return 1; }
  for path in \
    '.github/workflows/elf-d12-add-adaptive.yml' \
    'scripts/test-elf-d12-add-ci-policy.sh' \
    'scripts/**' 'src/**' 'external/sens' 'refs/fpc-toolchain.properties'; do
    need_line "$events" "      - '$path'" "PR не охоплює $path" || return 1
  done
  if grep -Fq 'python3' "$workflow" || grep -Fq '.py' "$workflow"; then
    fail "workflow досі містить Python або старий guard"
    return 1
  fi

  need_contains "$native" 'runs-on: ubuntu-24.04' "native runner змінено" || return 1
  need_contains "$native" 'bash ./scripts/fpc-restore.sh' "native втратив pinned FPC" || return 1
  need_contains "$native" 'apt-get install -y --no-install-recommends binutils git' "native toolchain dependencies змінено" || return 1
  need_contains "$native" 'timeout 12s bash scripts/test-elf-d12-add-ci-policy.sh' "Bash policy guard не запускається" || return 1
  need_contains "$native" 'timeout 950s bash scripts/test-elfd12addpotikadaptive.sh' "native D12/D24 witness не запускається" || return 1
  for heavy in 'cargo build' 'rust-toolchain' 'install-zig' 'sens-oracle'; do
    if contains "$native" "$heavy"; then fail "дорогий oracle потрапив у native job: $heavy"; return 1; fi
  done

  need_contains "$oracle" "if: github.event_name == 'workflow_dispatch'" "pinned oracle дозволено не лише вручну" || return 1
  need_contains "$oracle" 'needs: native' "manual oracle не залежить від native PASS" || return 1
  need_contains "$oracle" 'repository: juv4uk/sens' "втрачено незалежний SENS checkout" || return 1
  need_contains "$oracle" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' "змінено pinned SENS authority" || return 1
  need_contains "$oracle" 'dtolnay/rust-toolchain@1.99.0' "втрачено pinned Rust toolchain" || return 1
  need_contains "$oracle" './sens-oracle/.github/actions/install-zig' "втрачено pinned Zig installer" || return 1
  need_contains "$oracle" 'cargo build --locked -p sens-cli --bin sens' "втрачено незалежну збірку SENS" || return 1
  need_contains "$oracle" "REQUIRE_SENS_ORACLE: '1'" "oracle може непомітно пропускатися" || return 1
  need_contains "$oracle" 'timeout 950s bash scripts/test-elfd12addpotikadaptive.sh' "manual run не перевіряє parity" || return 1

  if grep -Fq 'python3' "$machine" || grep -Fq '.py' "$machine"; then
    fail "machine witness досі викликає Python"
    return 1
  fi
  need_contains "$machine" 'od -An -tu8 -j "$offset" -N 8 "$ELF"' "втрачено ELF64 file-size поля" || return 1
  need_contains "$machine" "grep -Fq '4489c04401c889c3' \"$TMP/elf.hex\"" "втрачено нативний ADD signature" || return 1
  need_contains "$machine" "grep -Fq '81e3ffffff00' \"$TMP/elf.hex\"" "втрачено D24 fast-path signature" || return 1
  need_contains "$machine" "grep -Fq '4883f8050f85' \"$TMP/elf.hex\"" "втрачено write(5) boundary signature" || return 1
  need_contains "$machine" 'test "$small" -eq 13 && test "$wide" -eq 3' "ослаблено кількість D12/D24 випадків" || return 1
  need_contains "$machine" 'test "$oracle" -eq 16' "ослаблено незалежні parity cases" || return 1
  need_contains "$machine" 'test "$neg" -eq 12' "ослаблено негативний потік" || return 1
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
mutate "$WORKFLOW" "$TMP/w2" '  workflow_dispatch:' ''
reject_mutation 'manual trigger removed' "$TMP/w2" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w3" "    if: github.event_name == 'workflow_dispatch'" '    if: always()'
reject_mutation 'oracle guard weakened' "$TMP/w3" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w4" '    needs: native' ''
reject_mutation 'oracle detached from native' "$TMP/w4" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w5" "REQUIRE_SENS_ORACLE: '1'" "REQUIRE_SENS_ORACLE: '0'"
reject_mutation 'oracle made optional' "$TMP/w5" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w6" 'run: timeout 950s bash scripts/test-elfd12addpotikadaptive.sh' 'run: echo skipped'
reject_mutation 'native witness skipped' "$TMP/w6" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w7" 'ref: 2c498b35af53c085450eac6f51b87facf7f9aa47' 'ref: main'
reject_mutation 'moving SENS pin' "$TMP/w7" "$MACHINE"
mutate "$WORKFLOW" "$TMP/w8" 'sudo apt-get install -y --no-install-recommends binutils git' 'sudo apt-get install -y --no-install-recommends binutils git python3'
reject_mutation 'Python reintroduced into runner' "$TMP/w8" "$MACHINE"
mutate "$MACHINE" "$TMP/m9" 'od -An -tu8 -j "$offset" -N 8 "$ELF"' ':'
reject_mutation 'ELF size proof removed' "$WORKFLOW" "$TMP/m9"
mutate "$MACHINE" "$TMP/m10" "grep -Fq '81e3ffffff00' \"$TMP/elf.hex\"" 'true'
reject_mutation 'D24 signature check removed' "$WORKFLOW" "$TMP/m10"
mutate "$MACHINE" "$TMP/m11" 'test "$small" -eq 13 && test "$wide" -eq 3' 'true'
reject_mutation 'positive cases weakened' "$WORKFLOW" "$TMP/m11"
mutate "$MACHINE" "$TMP/m12" 'test "$neg" -eq 12' 'true'
reject_mutation 'negative cases weakened' "$WORKFLOW" "$TMP/m12"
mutate "$MACHINE" "$TMP/m13" 'test "$oracle" -eq 16' 'true'
reject_mutation 'parity cases weakened' "$WORKFLOW" "$TMP/m13"

printf 'G6.170-ПОЛІТИКА-ГАРАЗД events=PR+manual native=FPC/ELF manual=FPC+SENS-oracle mutations=13 python=none energy=NOT-MEASURED\n'
