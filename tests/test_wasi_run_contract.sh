#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
# Fake-runtime contract tests only; these do NOT constitute a real guest receipt.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
runner="$root/scripts/wasi-run.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

mkdir -p "$tmp/bin" "$tmp/empty"
: > "$tmp/module.wasm"
cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
if [ "${1-}" = "--version" ]; then
  echo "wasmtime ${FAKE_VERSION:-51.0.0}"
  exit 0
fi
[ "${1-}" = run ] && shift
cat >/dev/null
printf '%s' "${FAKE_STDOUT-}"
printf '%s' "${FAKE_STDERR-}" >&2
exit "${FAKE_EXIT:-0}"
FAKE
cat > "$tmp/bin/wasmer" <<'FAKE'
#!/usr/bin/env bash
if [ "${1-}" = "--version" ]; then
  echo "wasmer ${FAKE_VERSION:-5.0.0}"
  exit 0
fi
[ "${1-}" = run ] && shift
cat >/dev/null
printf '%s' "${FAKE_STDOUT-}"
printf '%s' "${FAKE_STDERR-}" >&2
exit "${FAKE_EXIT:-0}"
FAKE
chmod +x "$tmp/bin/wasmtime" "$tmp/bin/wasmer"

fail=0
check() {
  local name=$1 expected=$2
  shift 2
  set +e
  "$@" >"$tmp/result.out" 2>"$tmp/result.err"
  local actual=$?
  set -e
  if [ "$actual" -eq "$expected" ]; then
    printf 'ok   %s (exit %s)\n' "$name" "$actual"
  else
    printf 'FAIL %s (exit %s; expected %s)\n' "$name" "$actual" "$expected" >&2
    cat "$tmp/result.err" >&2
    fail=$((fail+1))
  fi
}

check usage 64 env PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$runner"
check missing-module 64 env PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$runner" "$tmp/no.wasm" ok
check invalid-expected-exit 64 env PATH="$tmp/bin:/usr/bin:/bin" /bin/bash "$runner" "$tmp/module.wasm" ok '' 999
check no-runtime 2 env PATH="$tmp/empty" /bin/bash "$runner" "$tmp/module.wasm" ok
check runtime-version-mismatch 2 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_VERSION=50.0.0 "$runner" "$tmp/module.wasm" ok
check unsupported-runtime 64 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=node "$runner" "$tmp/module.wasm" ok

check positive-exact-bytes 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT=$'hello\n' "$runner" "$tmp/module.wasm" $'hello\n'
check expected-negative-exit 0 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_EXIT=1 FAKE_STDOUT= FAKE_STDERR=$'refused\n' "$runner" "$tmp/module.wasm" '' '' 1 $'refused\n'
check unexpected-exit 1 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_EXIT=1 "$runner" "$tmp/module.wasm" ''
check stdout-mismatch 1 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDOUT=wrong "$runner" "$tmp/module.wasm" expected
check stderr-mismatch 1 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_STDERR=warning "$runner" "$tmp/module.wasm" ''
check runtime-trap 3 env PATH="$tmp/bin:/usr/bin:/bin" FAKE_EXIT=134 FAKE_STDERR='wasm trap: unreachable' "$runner" "$tmp/module.wasm" ''
check pinned-wasmer 0 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=wasmer WASI_RUNTIME_VERSION=5.0.0 FAKE_STDOUT=ok "$runner" "$tmp/module.wasm" ok

# File-based expected output also preserves a trailing newline byte-for-byte.
printf 'file-output\n' > "$tmp/expected.stdout"
printf 'file-error\n' > "$tmp/expected.stderr"
check expected-files 0 env PATH="$tmp/bin:/usr/bin:/bin" WASI_EXPECTED_STDOUT_FILE="$tmp/expected.stdout" WASI_EXPECTED_STDERR_FILE="$tmp/expected.stderr" FAKE_STDOUT=$'file-output\n' FAKE_STDERR=$'file-error\n' "$runner" "$tmp/module.wasm" ''

# Concurrent runtime failures must retain their own stderr, not overwrite a shared path.
set +e
env PATH="$tmp/bin:/usr/bin:/bin" FAKE_EXIT=134 FAKE_STDERR='wasm trap: alpha' "$runner" "$tmp/module.wasm" '' >"$tmp/a.out" 2>"$tmp/a.err" & pid_a=$!
env PATH="$tmp/bin:/usr/bin:/bin" FAKE_EXIT=134 FAKE_STDERR='wasm trap: beta' "$runner" "$tmp/module.wasm" '' >"$tmp/b.out" 2>"$tmp/b.err" & pid_b=$!
wait "$pid_a"; code_a=$?
wait "$pid_b"; code_b=$?
set -e
if [ "$code_a" -eq 3 ] && [ "$code_b" -eq 3 ] && grep -q 'alpha' "$tmp/a.err" && grep -q 'beta' "$tmp/b.err"; then
  echo 'ok   concurrent-private-stderr'
else
  echo "FAIL concurrent-private-stderr (a=$code_a b=$code_b)" >&2
  cat "$tmp/a.err" "$tmp/b.err" >&2
  fail=$((fail+1))
fi

if [ "$fail" -ne 0 ]; then
  printf '\n%d test(s) failed\n' "$fail" >&2
  exit 1
fi
printf '\nwasi-run contract: all fake-runtime tests passed; no real WASM guest was executed\n'
