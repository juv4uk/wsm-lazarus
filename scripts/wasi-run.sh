#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Детермінований запуск WASI-модуля через Wasmtime.
#
# Вжиток зберігає старий інтерфейс wasi-chain.sh:
#   wasi-run.sh <module.wasm> <expected-line|expected-file|-> [stdin-text] [expected-exit]
#   WASI_EXPECTED_EXIT=1 wasi-run.sh module.wasm 'відмова'
#   WASI_STDIN_FILE=input.bin wasi-run.sh module.wasm expected.txt
#
# '-' читає очікуваний stdout з stdin самого runner-а. Для stdin гостя
# використовуйте третій аргумент або WASI_STDIN_FILE.
#
# WASI_MODE=acceptance вимагає явні WASI_RUNTIME=wasmtime та WASI_PIN=51.0.0.
# За замовчуванням режим exploratory: вибір усе одно детермінований
# (тільки wasmtime), але версія явно не видається за pinned acceptance.
#
# Коди runner-а: 0 збіг; 1 mismatch; 2 runtime/pin недоступний; 3 збій
# Wasmtime/trap; 64 usage або некоректний ввід. Гостьові exit 0..125 підтримані;
# 126..255 зарезервовані для діагностики процесу/сигналів і не допускаються.
# Цей скрипт не перевіряє імпорти, grants чи семантику мови.
set -Eeuo pipefail

usage() {
  cat >&2 <<'USAGE'
usage: wasi-run.sh <module.wasm> <expected-line|expected-file|-> [stdin-text] [expected-exit]

  acceptance: WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0
  exploratory: WASI_MODE=exploratory (default), only wasmtime, no pinned claim
  guest stdin: third positional argument or WASI_STDIN_FILE=/path/to/input
  expected stdout: literal line (one LF is added), file (byte-exact), or - (read stdin)
USAGE
  exit 64
}

runner_fail() {
  local code="$1" state="$2"
  shift 2
  printf 'WASI-RUN|%s' "$state" >&2
  for field in "$@"; do printf '|%s' "$field" >&2; done
  printf '\n' >&2
  exit "$code"
}

[[ "$#" -ge 2 && "$#" -le 4 ]] || usage
module="$1"
expected_arg="$2"
stdin_text="${3-}"
expected_exit="${4-${WASI_EXPECTED_EXIT:-0}}"

[[ -f "$module" && -r "$module" ]] || runner_fail 64 bad-args "module-not-readable=$module"

case "$expected_exit" in
  ''|*[!0-9]*) runner_fail 64 bad-args expected-exit-must-be-integer ;;
esac
# Avoid octal interpretation and integer overflow on unbounded input.
[[ ${#expected_exit} -le 3 ]] || runner_fail 64 bad-args expected-exit-out-of-range
expected_exit_num=$((10#$expected_exit))
(( expected_exit_num <= 125 )) || runner_fail 64 bad-args expected-exit-supported-range=0..125

mode="${WASI_MODE:-exploratory}"
case "$mode" in
  acceptance)
    [[ "${WASI_RUNTIME-}" == wasmtime ]] || runner_fail 2 no-runtime acceptance-requires-WASI_RUNTIME=wasmtime
    [[ "${WASI_PIN-}" == 51.0.0 ]] || runner_fail 2 pin-mismatch acceptance-requires-WASI_PIN=51.0.0
    runtime=wasmtime
    pin=51.0.0
    ;;
  exploratory)
    runtime="${WASI_RUNTIME:-wasmtime}"
    [[ "$runtime" == wasmtime ]] || runner_fail 2 no-runtime exploratory-runtime-must-be-wasmtime
    pin="${WASI_PIN-}"
    ;;
  *) runner_fail 64 bad-args "unknown-mode=$mode" ;;
esac

command -v "$runtime" >/dev/null 2>&1 || runner_fail 2 no-runtime "runtime=$runtime-not-found"
if ! version_line="$("$runtime" --version 2>&1)"; then
  runner_fail 3 runtime-failure runtime-version-command-failed
fi
if [[ "$version_line" =~ ^wasmtime[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
  version="${BASH_REMATCH[1]}"
else
  runner_fail 2 pin-mismatch "unrecognized-version=$version_line"
fi
if [[ -n "$pin" && "$version" != "$pin" ]]; then
  runner_fail 2 pin-mismatch "expected=$pin" "actual=$version"
fi

# Кожен запуск має власні файли; паралельні guest stderr/stdout не перетинаються.
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/wasi-run.XXXXXXXX")"
cleanup() { rm -rf -- "$tmp_dir"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
expected_file="$tmp_dir/expected.stdout"
actual_file="$tmp_dir/actual.stdout"
stderr_file="$tmp_dir/wasmtime.stderr"
stdin_file="$tmp_dir/guest.stdin"

if [[ "$expected_arg" == - ]]; then
  cat > "$expected_file"
elif [[ -f "$expected_arg" ]]; then
  [[ -r "$expected_arg" ]] || runner_fail 64 bad-args expected-stdout-file-not-readable
  cp -- "$expected_arg" "$expected_file"
else
  # Literal mode means one logical line. Preserve an existing LF; add one only
  # when the final byte is not LF. Do not use command substitution on the file.
  printf '%s' "$expected_arg" > "$expected_file"
  if [[ -s "$expected_file" ]]; then
    last_byte="$(tail -c 1 "$expected_file" | od -An -tu1 | tr -d '[:space:]')"
    [[ "$last_byte" == 10 ]] || printf '\n' >> "$expected_file"
  fi
fi

if [[ -n "${WASI_STDIN_FILE-}" ]]; then
  [[ -f "$WASI_STDIN_FILE" && -r "$WASI_STDIN_FILE" ]] || runner_fail 64 bad-args guest-stdin-file-not-readable
  cp -- "$WASI_STDIN_FILE" "$stdin_file"
else
  printf '%s' "$stdin_text" > "$stdin_file"
fi

set +e
"$runtime" run "$module" < "$stdin_file" > "$actual_file" 2> "$stderr_file"
guest_exit=$?
set -e

# Wasmtime 51 maps WASI proc_exit to its process status, but traps abort with a
# signal-derived status and a diagnostic. Guest codes 126..255 are deliberately
# outside this runner's supported contract so they cannot be confused with that.
if (( guest_exit >= 126 )) || grep -Eq '^(Error:|error:)' "$stderr_file"; then
  printf 'WASI-RUN|failed|mode=%s|runtime=%s|version=%s|guest_status=%s\n' \
    "$mode" "$runtime" "$version" "$guest_exit" >&2
  tail -n 20 "$stderr_file" >&2 || true
  exit 3
fi

stdout_ok=0
cmp -s -- "$expected_file" "$actual_file" && stdout_ok=1
exit_ok=0
(( guest_exit == expected_exit_num )) && exit_ok=1

if (( stdout_ok == 1 && exit_ok == 1 )); then
  pin_label="${pin:-NOT_VERIFIED}"
  printf 'WASI-RUN|ok|mode=%s|runtime=%s|version=%s|pin=%s|guest_exit=%s\n' \
    "$mode" "$runtime" "$version" "$pin_label" "$guest_exit"
  exit 0
fi

{
  pin_label="${pin:-NOT_VERIFIED}"
  printf 'WASI-RUN|mismatch|mode=%s|runtime=%s|version=%s|pin=%s\n' \
    "$mode" "$runtime" "$version" "$pin_label"
  printf 'expected_exit=%s actual_exit=%s stdout_match=%s\n' \
    "$expected_exit_num" "$guest_exit" "$stdout_ok"
  if (( stdout_ok == 0 )); then
    echo '--- expected stdout (hex, first 256 bytes) ---'
    head -c 256 "$expected_file" | od -An -tx1
    echo '--- actual stdout (hex, first 256 bytes) ---'
    head -c 256 "$actual_file" | od -An -tx1
  fi
  if [[ -s "$stderr_file" ]]; then
    echo '--- guest stderr (tail) ---'
    tail -n 10 "$stderr_file"
  fi
} >&2
exit 1
