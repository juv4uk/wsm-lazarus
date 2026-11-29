#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Запустити один WASI P1 core module і звірити весь спостережуваний контракт.
# Це runner stdout/stderr/exit, а не перевірка imports чи capabilities.
set -euo pipefail

usage() {
  echo "usage: $0 <module.wasm> <expected-stdout> [stdin-text] [expected-exit] [expected-stderr]" >&2
  echo "env: WASI_RUNTIME=wasmtime|wasmer|wasm3 WASI_RUNTIME_VERSION=<exact-version>" >&2
  echo "env: WASI_EXPECTED_STDOUT_FILE=<file> WASI_EXPECTED_STDERR_FILE=<file>" >&2
  exit 64
}

[ "$#" -ge 2 ] || usage
module=$1
expected_stdout=$2
stdin_text=${3-}
expected_exit=${4:-${WASI_EXPECTED_EXIT:-0}}
expected_stderr=${5-}

[ -f "$module" ] || { echo "WASI-RUN|bad-module-path|$module" >&2; exit 64; }
case "$expected_exit" in
  ''|*[!0-9]*) echo "WASI-RUN|invalid-expected-exit|$expected_exit" >&2; exit 64 ;;
esac
[ "$expected_exit" -le 255 ] || { echo "WASI-RUN|invalid-expected-exit|$expected_exit" >&2; exit 64; }

runtime=${WASI_RUNTIME:-wasmtime}
case "$runtime" in
  wasmtime|wasmer|wasm3) ;;
  *) echo "WASI-RUN|unsupported-runtime|$runtime" >&2; exit 64 ;;
esac
command -v "$runtime" >/dev/null 2>&1 || {
  echo "WASI-RUN|no-runtime|$runtime" >&2
  exit 2
}

version_output=$("$runtime" --version 2>&1) || {
  echo "WASI-RUN|runtime-version-command-failed|$runtime" >&2
  printf '%s\n' "$version_output" >&2
  exit 2
}
actual_version=$(printf '%s\n' "$version_output" | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 || true)
expected_version=${WASI_RUNTIME_VERSION:-}
if [ -z "$expected_version" ]; then
  if [ "$runtime" = "wasmtime" ]; then
    expected_version=51.0.0
  else
    echo "WASI-RUN|runtime-version-pin-required|$runtime" >&2
    exit 2
  fi
fi
if [ -z "$actual_version" ] || [ "$actual_version" != "$expected_version" ]; then
  echo "WASI-RUN|runtime-version-mismatch|runtime=$runtime|expected=$expected_version|actual=${actual_version:-unknown}" >&2
  exit 2
fi

# Each invocation owns a private directory. Never share a fixed /tmp stderr path.
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/wasi-run.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM
stdout_file="$tmpdir/stdout"
stderr_file="$tmpdir/stderr"
expected_stdout_file="$tmpdir/expected.stdout"
expected_stderr_file="$tmpdir/expected.stderr"

if [ -n "${WASI_EXPECTED_STDOUT_FILE:-}" ]; then
  [ -f "$WASI_EXPECTED_STDOUT_FILE" ] || { echo "WASI-RUN|missing-expected-stdout-file" >&2; exit 64; }
  cp "$WASI_EXPECTED_STDOUT_FILE" "$expected_stdout_file"
else
  # printf without an added newline preserves the caller's exact argument bytes.
  printf '%s' "$expected_stdout" > "$expected_stdout_file"
fi
if [ -n "${WASI_EXPECTED_STDERR_FILE:-}" ]; then
  [ -f "$WASI_EXPECTED_STDERR_FILE" ] || { echo "WASI-RUN|missing-expected-stderr-file" >&2; exit 64; }
  cp "$WASI_EXPECTED_STDERR_FILE" "$expected_stderr_file"
else
  printf '%s' "$expected_stderr" > "$expected_stderr_file"
fi

run_guest() {
  case "$runtime" in
    wasmtime) wasmtime run "$module" ;;
    wasmer) wasmer run "$module" ;;
    wasm3) wasm3 "$module" ;;
  esac
}

set +e
printf '%s' "$stdin_text" | run_guest > "$stdout_file" 2> "$stderr_file"
guest_exit=$?
set -e

stdout_matches=0
stderr_matches=0
cmp -s "$expected_stdout_file" "$stdout_file" && stdout_matches=1
cmp -s "$expected_stderr_file" "$stderr_file" && stderr_matches=1

if [ "$guest_exit" -eq "$expected_exit" ] && [ "$stdout_matches" -eq 1 ] && [ "$stderr_matches" -eq 1 ]; then
  printf 'WASI-RUN|ok|runtime=%s|version=%s|exit=%s\n' "$runtime" "$actual_version" "$guest_exit"
  exit 0
fi

# Traps/instantiation/link failures are host/runtime failures, not guest negative
# witnesses. Match known runtime diagnostics only after checking expected stderr.
if [ "$stderr_matches" -ne 1 ] && grep -qiE 'wasm trap|trap occurred|failed to instantiate|failed to run module|error while executing|runtime error|unknown import|failed to link|cannot find import' "$stderr_file"; then
  echo "WASI-RUN|runtime-failure|runtime=$runtime|version=$actual_version|status=$guest_exit" >&2
  tail -n 10 "$stderr_file" >&2 || true
  exit 3
fi

{
  printf 'WASI-RUN|mismatch|runtime=%s|version=%s\n' "$runtime" "$actual_version"
  printf 'expected-exit=%s observed-exit=%s\n' "$expected_exit" "$guest_exit"
  printf 'stdout-match=%s stderr-match=%s\n' "$stdout_matches" "$stderr_matches"
} >&2
exit 1
