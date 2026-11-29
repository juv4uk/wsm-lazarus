#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Спільний acceptance-адаптер запуску WASI-модуля для екосистеми власника.
#
# usage:
#   wasi-run.sh <module.wasm> <expected-stdout-file-or--> [expected-exit]
#   printf 'line\n' | wasi-run.sh mod.wasm - 0
#
# Якщо другий аргумент є «-», очікуваний stdout читається з stdin скрипта
# (не з guest). Для guest stdin використовуйте WASI_STDIN_FILE.
#
# Змінні середовища:
#   WASI_RUNTIME   — лише «wasmtime» для acceptance (обов'язково)
#   WASI_PIN       — default 51.0.0; exact match із `wasmtime --version`
#   WASI_STDIN_FILE — опційний файл як stdin guest
#
# Коди виходу runner-а (не guest):
#   0  — guest exit і stdout збіглися з очікуваним
#   1  — mismatch (exit або stdout)
#   2  — немає/не той runtime або pin
#   3  — runtime є, invoke впав (не guest exit)
#   64 — usage / bad args
#
# Це не перевірка import allowlist і не semantic oracle мови.
set -euo pipefail

usage() {
  echo "usage: $0 <module.wasm> <expected-stdout-file|-> [expected-exit]" >&2
  echo "  WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 (acceptance)" >&2
  exit 64
}

[ "$#" -ge 2 ] || usage

module="$1"
expected_arg="$2"
expected_exit="${3:-0}"

case "$expected_exit" in
  ''|*[!0-9]*)
    echo "WASI-RUN|bad-args|expected-exit must be non-negative integer" >&2
    exit 64
    ;;
esac

[ -f "$module" ] || {
  echo "WASI-RUN|bad-args|no such module: $module" >&2
  exit 64
}

# --- runtime selection: acceptance = explicit wasmtime only ---
runtime="${WASI_RUNTIME-}"
pin="${WASI_PIN:-51.0.0}"

if [ -z "$runtime" ]; then
  echo "WASI-RUN|no-runtime|set WASI_RUNTIME=wasmtime for acceptance" >&2
  exit 2
fi

if [ "$runtime" != "wasmtime" ]; then
  echo "WASI-RUN|no-runtime|acceptance allows only wasmtime, got: $runtime" >&2
  exit 2
fi

if ! command -v wasmtime >/dev/null 2>&1; then
  echo "WASI-RUN|no-runtime|wasmtime binary absent" >&2
  exit 2
fi

ver_line="$(wasmtime --version 2>/dev/null | head -n1 || true)"
# Examples: "wasmtime 51.0.0" or "wasmtime-cli 51.0.0"
if ! printf '%s' "$ver_line" | grep -Eq "(^| )${pin}([ -]|\$)"; then
  echo "WASI-RUN|no-runtime|pin=$pin actual=$ver_line" >&2
  exit 2
fi

# --- expected stdout (preserve trailing newlines) ---
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

expected_file="$tmp_dir/expected.stdout"
actual_file="$tmp_dir/actual.stdout"
err_file="$tmp_dir/actual.stderr"

if [ "$expected_arg" = "-" ]; then
  cat >"$expected_file"
elif [ -f "$expected_arg" ]; then
  cp "$expected_arg" "$expected_file"
else
  # Treat as literal single line without requiring caller to make a file.
  # Append newline only if the string is non-empty and has no trailing LF.
  printf '%s' "$expected_arg" >"$expected_file"
  if [ -s "$expected_file" ] && [ "$(tail -c1 "$expected_file" | wc -l)" -eq 0 ]; then
    printf '\n' >>"$expected_file"
  fi
fi

# --- run guest ---
set +e
if [ -n "${WASI_STDIN_FILE-}" ]; then
  wasmtime run "$module" <"$WASI_STDIN_FILE" >"$actual_file" 2>"$err_file"
else
  wasmtime run "$module" < /dev/null >"$actual_file" 2>"$err_file"
fi
guest_ec=$?
set -e

# Distinguish runner crash (signal/abnormal) from normal guest exit codes.
# wasmtime returns guest exit code for normal proc_exit.
if [ "$guest_ec" -ge 128 ]; then
  echo "WASI-RUN|failed|runtime=wasmtime pin=$pin guest_ec=$guest_ec" >&2
  tail -n 20 "$err_file" >&2 || true
  exit 3
fi

stdout_ok=0
if cmp -s "$expected_file" "$actual_file"; then
  stdout_ok=1
fi

exit_ok=0
if [ "$guest_ec" -eq "$expected_exit" ]; then
  exit_ok=1
fi

if [ "$stdout_ok" -eq 1 ] && [ "$exit_ok" -eq 1 ]; then
  echo "WASI-RUN|ok|runtime=wasmtime|pin=$pin|guest_exit=$guest_ec"
  exit 0
fi

{
  echo "WASI-RUN|mismatch|runtime=wasmtime|pin=$pin"
  echo "expected_exit=$expected_exit actual_exit=$guest_ec"
  echo "stdout_ok=$stdout_ok"
  if [ "$stdout_ok" -eq 0 ]; then
    echo "--- expected stdout (hex) ---"
    head -c 256 "$expected_file" | od -An -tx1
    echo "--- actual stdout (hex) ---"
    head -c 256 "$actual_file" | od -An -tx1
  fi
  if [ -s "$err_file" ]; then
    echo "--- stderr (tail) ---"
    tail -n 10 "$err_file"
  fi
} >&2
exit 1
