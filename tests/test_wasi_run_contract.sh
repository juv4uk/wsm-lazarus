#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Contract tests for scripts/wasi-run.sh (runner only — not real module proof).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
runner="$root/scripts/wasi-run.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
check() {
  local name="$1" expected_code="$2"
  shift 2
  set +e
  "$@" >"$tmp/out" 2>"$tmp/err"
  local code=$?
  set -e
  if [ "$code" -ne "$expected_code" ]; then
    echo "FAIL $name: exit $code, expected $expected_code" >&2
    sed -n '1,5p' "$tmp/err" >&2 || true
    fail=$((fail + 1))
  else
    echo "ok   $name"
  fi
}

install_fake_wasmtime() {
  local body="$1"
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/wasmtime" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = "--version" ]; then
  echo "wasmtime 51.0.0"
  exit 0
fi
$body
EOF
  chmod +x "$tmp/bin/wasmtime"
}

: > "$tmp/fake.wasm"
export WASI_RUNTIME=wasmtime
export WASI_PIN=51.0.0

# 1. usage
check "usage" 64 /bin/bash "$runner"

# 2. missing module
check "missing-module" 64 env WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 /bin/bash "$runner" "$tmp/absent.wasm" "x"

# 3. no WASI_RUNTIME
check "no-runtime-env" 2 env -u WASI_RUNTIME /bin/bash "$runner" "$tmp/fake.wasm" "x"

# 4. non-wasmtime refused
check "refuse-node" 2 env WASI_RUNTIME=node /bin/bash "$runner" "$tmp/fake.wasm" "x"

# 5. parity: stdout match, exit 0
install_fake_wasmtime 'echo "WASI-PROBE|ok|1000|500500"; exit 0'
check "parity" 0 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 \
  /bin/bash "$runner" "$tmp/fake.wasm" "WASI-PROBE|ok|1000|500500" 0

# 6. stdout mismatch
install_fake_wasmtime 'echo "other"; exit 0'
check "stdout-mismatch" 1 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 \
  /bin/bash "$runner" "$tmp/fake.wasm" "WASI-PROBE|ok|1000|500500" 0

# 7. negative witness: expected guest exit 1
install_fake_wasmtime 'echo "reject"; exit 1'
check "negative-exit-ok" 0 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 \
  /bin/bash "$runner" "$tmp/fake.wasm" "reject" 1

# 8. unexpected guest exit
install_fake_wasmtime 'echo "x"; exit 7'
check "exit-mismatch" 1 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 \
  /bin/bash "$runner" "$tmp/fake.wasm" "x" 0

# 9. pin mismatch
install_fake_wasmtime 'echo hi; exit 0'
# overwrite version only
cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
if [ "${1-}" = "--version" ]; then
  echo "wasmtime 50.0.0"
  exit 0
fi
echo hi
exit 0
FAKE
chmod +x "$tmp/bin/wasmtime"
check "pin-mismatch" 2 env PATH="$tmp/bin:/usr/bin:/bin" WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 \
  /bin/bash "$runner" "$tmp/fake.wasm" "hi" 0

if [ "$fail" -ne 0 ]; then
  echo "$fail case(s) failed" >&2
  exit 1
fi
echo "wasi-run contract: all cases ok"
