#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
# Fake-tool regression tests; does not install or run Free Pascal/Wasmtime.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
probe="$root/scripts/wasi-probe.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

cat > "$tmp/bin/host-fpc" <<'FAKE'
#!/usr/bin/env bash
case "${1:-}" in
  -iV) echo 3.2.2-test-host; exit 0 ;;
  -i) echo 'fake host compiler'; exit 0 ;;
esac
printf '%s\n' "$*" >> "$HOST_ARG_LOG"
outdir=.; outname=a.out
for arg in "$@"; do case "$arg" in -FE*) outdir="${arg#-FE}";; -o*) outname="${arg#-o}";; esac; done
mkdir -p "$outdir"
cat > "$outdir/$outname" <<'NATIVE'
#!/usr/bin/env bash
read -r input || exit 2
[[ "$input" == 1000 ]] || exit 2
printf 'WASI-PROBE|ok|1000|500500\n'
NATIVE
chmod +x "$outdir/$outname"
FAKE

cat > "$tmp/bin/wasi-fpc" <<'FAKE'
#!/usr/bin/env bash
case "${1:-}" in
  -iV) echo 3.3.1-test-cross; exit 0 ;;
  -iVDW) echo '3.3.1-test-cross build-id'; exit 0 ;;
  -i) echo 'fake WASI cross compiler'; exit 0 ;;
esac
printf '%s\n' "$*" >> "$ARG_LOG"
case "${BUILD_MODE:-success}" in
  target-absent) echo "The Makefile doesn't support target wasm32-wasip1" >&2; exit 1 ;;
  target-selector-absent) echo 'Illegal parameter: -Twasip1' >&2; exit 1 ;;
  wrong-invocation) echo 'Illegal parameter: --unexpected-option' >&2; exit 1 ;;
  build-failed) echo 'cannot find WASI sysroot linker' >&2; exit 1 ;;
  success)
    [[ " $* " == *' -Pwasm32 '* ]] || { echo 'missing CPU selector' >&2; exit 9; }
    [[ " $* " == *' -Twasip1 '* ]] || { echo 'missing OS selector' >&2; exit 9; }
    outdir=.; outname=a.out
    for arg in "$@"; do case "$arg" in -FE*) outdir="${arg#-FE}";; -o*) outname="${arg#-o}";; esac; done
    mkdir -p "$outdir"
    printf '\000asm\001\000\000\000' > "$outdir/$outname"
    ;;
  *) echo "unknown fake build mode: $BUILD_MODE" >&2; exit 10 ;;
esac
FAKE

cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
if [[ "${1:-}" == --version ]]; then echo "${FAKE_RUNTIME_VERSION:-wasmtime 51.0.0}"; exit 0; fi
[[ "${1:-}" == run ]] || exit 11
read -r input || exit 2
[[ "$input" == 1000 ]] || exit 2
case "${RUN_MODE:-parity}" in
  parity) printf 'WASI-PROBE|ok|1000|500500\n' ;;
  mismatch) printf 'WASI-PROBE|ok|1000|500499\n' ;;
  runtime-failed) echo 'runtime trap' >&2; exit 7 ;;
  *) echo "unknown fake run mode: $RUN_MODE" >&2; exit 12 ;;
esac
FAKE
chmod +x "$tmp/bin/"*

fail() { echo "FAIL: $*" >&2; exit 1; }
contains() { grep -Fq -- "$2" "$1" || fail "$1 missing '$2'"; }

run_case() {
  local name="$1" expected="$2" expected_rc="$3" build_mode="$4" run_mode="$5" runtime="$6"
  local out="$tmp/out-$name" log="$tmp/args-$name" host_log="$tmp/host-args-$name" rc
  mkdir -p "$out"; : > "$log"; : > "$host_log"
  set +e
  PATH="$tmp/bin:$PATH" FPC_HOST_BIN="$tmp/bin/host-fpc" FPC_WASI_BIN="$tmp/bin/wasi-fpc" \
    WASMTIME_BIN="$tmp/bin/wasmtime" WASI_PROBE_OUT="$out" ARG_LOG="$log" HOST_ARG_LOG="$host_log" \
    BUILD_MODE="$build_mode" RUN_MODE="$run_mode" FAKE_RUNTIME_VERSION="$runtime" \
    WASMTIME_EXPECTED_VERSION=51.0.0 bash "$probe" > "$tmp/$name.stdout" 2> "$tmp/$name.stderr"
  rc=$?
  set -e
  [[ "$rc" -eq "$expected_rc" ]] || fail "$name expected exit $expected_rc, got $rc"
  contains "$out/verdict.env" "result=$expected"
  if [[ "$build_mode" == success ]]; then
    contains "$log" '-Pwasm32'; contains "$log" '-Twasip1'
    contains "$host_log" '-owasi-probe-native'
    if grep -Fq -- '-Twasip1' "$host_log" || grep -Fq -- '-Pwasm32' "$host_log"; then fail 'native host compiler received WASI selectors'; fi
  fi
  echo "ok $name ($expected, exit $rc)"
}

run_case target-absent target-absent 0 target-absent parity 'wasmtime 51.0.0'
run_case selector-absent target-absent 0 target-selector-absent parity 'wasmtime 51.0.0'
run_case wrong-option wrong-invocation 1 wrong-invocation parity 'wasmtime 51.0.0'
run_case linker-missing not-verified 1 build-failed parity 'wasmtime 51.0.0'
run_case parity parity 0 success parity 'wasmtime 51.0.0'
run_case mismatch mismatch 1 success mismatch 'wasmtime 51.0.0'
run_case runtime-failed not-verified 1 success runtime-failed 'wasmtime 51.0.0'
run_case wrong-runtime not-verified 1 success parity 'wasmtime 27.0.0'

# Invalid caller-supplied FPC flags must fail before any compiler is invoked.
out="$tmp/out-bad-flags"; mkdir -p "$out"
set +e
PATH="$tmp/bin:$PATH" FPC_HOST_BIN="$tmp/bin/host-fpc" FPC_WASI_BIN="$tmp/bin/wasi-fpc" \
  FPC_WASI_FLAGS='-Twasm32-wasi' WASI_PROBE_OUT="$out" bash "$probe" >/dev/null 2>&1
rc=$?
set -e
[[ "$rc" -eq 1 ]] || fail "bad flags expected exit 1, got $rc"
contains "$out/verdict.env" 'result=wrong-invocation'
echo 'ok bad-flags (wrong-invocation, exit 1)'

# Missing runtime is a not-verified result, never target-absent.
out="$tmp/out-no-runtime"; mkdir -p "$out"
set +e
PATH="$tmp/bin:/usr/bin:/bin" FPC_HOST_BIN="$tmp/bin/host-fpc" FPC_WASI_BIN="$tmp/bin/wasi-fpc" \
  WASMTIME_BIN="$tmp/bin/missing-wasmtime" WASI_PROBE_OUT="$out" ARG_LOG="$tmp/args-no-runtime" \
  HOST_ARG_LOG="$tmp/host-args-no-runtime" BUILD_MODE=success RUN_MODE=parity \
  bash "$probe" >/dev/null 2>&1
rc=$?
set -e
[[ "$rc" -eq 1 ]] || fail "missing runtime expected exit 1, got $rc"
contains "$out/verdict.env" 'result=not-verified'
contains "$out/verdict.env" 'reason=wasmtime-not-found'
echo 'ok no-runtime (not-verified, exit 1)'
echo 'All fake WASI probe tests passed.'
