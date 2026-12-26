#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
# Contract tests only: fake Wasmtime validates runner behavior, not WASI execution.
set -Eeuo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
runner="$root/scripts/wasi-run.sh"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail=0

bash -n "$runner" || { echo 'FAIL runner shell syntax' >&2; exit 1; }
bash -n "$0" || { echo 'FAIL contract-test shell syntax' >&2; exit 1; }
echo 'ok   runner and contract-test shell syntax'

check() {
  local name="$1" expected_code="$2"
  shift 2
  local out="$tmp/out" err="$tmp/err" code
  set +e
  "$@" >"$out" 2>"$err"
  code=$?
  set -e
  if [[ "$code" -ne "$expected_code" ]]; then
    echo "FAIL $name: exit $code, expected $expected_code" >&2
    sed -n '1,12p' "$err" >&2 || true
    fail=$((fail+1))
  else
    echo "ok   $name"
  fi
}

install_fake_wasmtime() {
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
set -u
if [[ "${1-}" == --version ]]; then
  [[ "${FAKE_VERSION_STATUS:-0}" == 0 ]] || exit "$FAKE_VERSION_STATUS"
  printf 'wasmtime %s\n' "${FAKE_VERSION:-51.0.0}"
  exit 0
fi
[[ "${1-}" == run ]] || { echo 'Error: unexpected fake invocation' >&2; exit 2; }
module="${2-}"
case "${FAKE_BEHAVIOR:-print}" in
  print)
    [[ -n "${FAKE_STDERR-}" ]] && printf '%b' "$FAKE_STDERR" >&2
    printf '%b' "${FAKE_STDOUT:-WASI-PROBE|ok|1000|500500\n}"
    exit "${FAKE_EXIT:-0}"
    ;;
  invocation-failure)
    echo 'Error: failed to instantiate module' >&2
    exit 1
    ;;
  trap)
    echo 'Error: UnreachableCodeReached' >&2
    exit 134
    ;;
  stdin)
    cat
    exit 0
    ;;
  parallel)
    sleep 0.15
    case "${module##*/}" in
      alpha.wasm) printf 'alpha\n' ;;
      beta.wasm) printf 'beta\n' ;;
      *) exit 9 ;;
    esac
    exit 0
    ;;
  *) echo 'Error: unknown fake behavior' >&2; exit 2 ;;
esac
FAKE
  chmod +x "$tmp/bin/wasmtime"
}

: > "$tmp/module.wasm"
install_fake_wasmtime

# Usage, argument range, and missing input.
check usage 64 /bin/bash "$runner"
check missing-module 64 env WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/missing.wasm" x
check expected-exit-128-refused 64 env WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x '' 128
check expected-exit-256-refused 64 env WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x '' 256

# No automatic fallback to Node or another engine.
mkdir -p "$tmp/node-only"
cat > "$tmp/node-only/node" <<'NODE'
#!/bin/sh
printf 'not a WASI runner\n'
NODE
chmod +x "$tmp/node-only/node"
check no-runtime 2 env PATH="$tmp/node-only" WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x
check runtime-not-explicit 2 env -u WASI_RUNTIME WASI_MODE=acceptance WASI_PIN=51.0.0 PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$runner" "$tmp/module.wasm" x
check refuse-node 2 env WASI_MODE=acceptance WASI_RUNTIME=node WASI_PIN=51.0.0 PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$runner" "$tmp/module.wasm" x
check missing-pin 2 env -u WASI_PIN WASI_MODE=acceptance WASI_RUNTIME=wasmtime PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$runner" "$tmp/module.wasm" x

# Exact version token comparison: neither a different release nor regex lookalike passes.
check pin-51.0.1-refused 2 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_VERSION=51.0.1 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x
check pin-mismatch 2 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_VERSION=50.0.0 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" 'WASI-PROBE|ok|1000|500500'
check pin-regex-lookalike-refused 2 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_VERSION=51x0x0 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" 'WASI-PROBE|ok|1000|500500'
check version-command-failure 3 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_VERSION_STATUS=7 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x

# Acceptance success, byte-exact stdout and negative guest exit witness.
check expected-exit-125-boundary 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='boundary\n' FAKE_EXIT=125 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" boundary '' 125
check parity 0 env PATH="$tmp/bin:/usr/bin:/bin" WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" 'WASI-PROBE|ok|1000|500500' '' 0
check negative-exit-1 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='reject\n' FAKE_EXIT=1 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" reject '' 1
check exit-mismatch 1 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='x\n' FAKE_EXIT=7 WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x '' 0
check stdout-mismatch 1 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='different\n' WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" expected

# Invocation failure and trap are runner failures, not expected guest negatives.
check guest-error-prefix-fails-closed 3 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT="reject\n" FAKE_EXIT=1 FAKE_STDERR="Error: guest refusal" WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" reject "" 1
check invocation-failure 3 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_BEHAVIOR=invocation-failure WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" "" "" 1
check trap-failure 3 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_BEHAVIOR=trap WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" ""

# Exploratory mode remains visibly unpinned and uses only Wasmtime (old scheduled lane compatibility).
check exploratory-unpinned 0 env -u WASI_RUNTIME -u WASI_PIN PATH="$tmp/bin:/usr/bin:/bin" FAKE_VERSION=27.0.0 WASI_MODE=exploratory /bin/bash "$runner" "$tmp/module.wasm" 'WASI-PROBE|ok|1000|500500'
if ! grep -Fq 'mode=exploratory' "$tmp/out" || ! grep -Fq 'pin=NOT_VERIFIED' "$tmp/out"; then
  echo 'FAIL exploratory mode must not claim pinned acceptance' >&2
  fail=$((fail+1))
else
  echo 'ok   exploratory-mode-not-acceptance'
fi

# Existing expected-file bytes are preserved (no LF, one LF, two LF).
printf 'bytes' > "$tmp/expected-no-lf"
printf 'bytes\n' > "$tmp/expected-one-lf"
printf 'bytes\n\n' > "$tmp/expected-two-lf"
check expected-file-no-lf 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='bytes' WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" "$tmp/expected-no-lf"
check expected-file-one-lf 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='bytes\n' WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" "$tmp/expected-one-lf"
check expected-file-two-lf 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='bytes\n\n' WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" "$tmp/expected-two-lf"

# A trailing LF already present in a literal must not be doubled; two must stay two.
check literal-one-lf-not-doubled 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='bytes\n' WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" $'bytes\n'
check literal-two-lf-preserved 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT='bytes\n\n' WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" $'bytes\n\n'

# Guest stdin file is checked and supplied without conflating it with expected stdout.
printf 'input bytes\n' > "$tmp/guest.in"
check guest-stdin-inline 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_BEHAVIOR=stdin WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" 'inline payload' $'inline payload\n'
check guest-stdin-file 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_BEHAVIOR=stdin WASI_STDIN_FILE="$tmp/guest.in" WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" 'input bytes'
check guest-stdin-missing-file 64 env PATH="$tmp/bin:/usr/bin:/bin" WASI_STDIN_FILE="$tmp/no-input" WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/module.wasm" x

# '-' obtains byte-exact expected stdout from runner stdin while guest stdin stays separate.
printf 'from-file\n' > "$tmp/expected-from-stdin"
check expected-stdin-file 0 bash -c 'cat "$1" | env PATH="$2" WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 FAKE_STDOUT="from-file\n" /bin/bash "$3" "$4" -' _ "$tmp/expected-from-stdin" "$tmp/bin:/usr/bin:/bin" "$runner" "$tmp/module.wasm"

# Two concurrent processes must not share stdout/stderr temporary files.
: > "$tmp/alpha.wasm"; : > "$tmp/beta.wasm"
set +e
env PATH="$tmp/bin:/usr/bin:/bin" FAKE_BEHAVIOR=parallel WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/alpha.wasm" alpha > "$tmp/alpha.out" 2> "$tmp/alpha.err" &
pid_a=$!
env PATH="$tmp/bin:/usr/bin:/bin" FAKE_BEHAVIOR=parallel WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/beta.wasm" beta > "$tmp/beta.out" 2> "$tmp/beta.err" &
pid_b=$!
wait "$pid_a"; rc_a=$?
wait "$pid_b"; rc_b=$?
set -e
if [[ $rc_a -eq 0 && $rc_b -eq 0 ]] && grep -Fq 'guest_exit=0' "$tmp/alpha.out" && grep -Fq 'guest_exit=0' "$tmp/beta.out"; then
  echo 'ok   concurrent-invocations-isolated'
else
  echo "FAIL concurrent invocations: alpha=$rc_a beta=$rc_b" >&2
  cat "$tmp/alpha.err" "$tmp/beta.err" >&2
  fail=$((fail+1))
fi

if (( fail > 0 )); then
  echo "WASI-RUN-CONTRACT-FAIL cases=$fail" >&2
  exit 1
fi
echo 'WASI-RUN-CONTRACT-PASS'
