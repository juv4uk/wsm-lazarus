#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
# Fake-tool tests for the probe state machine; no FPC or Wasmtime installation.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
probe="$root/scripts/wasi-probe.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

cat > "$tmp/bin/fake-fpc-host" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-iV" ]]; then echo '3.2.2-test-host'; exit 0; fi
if [[ "${1:-}" == "-iVDW" ]]; then echo '3.2.2-test-host build-id'; exit 0; fi
if [[ "${1:-}" == "-i" ]]; then echo 'host compiler fake'; exit 0; fi
printf '%s\n' "$*" >> "$HOST_ARG_LOG"
outdir='.'
outname='a.out'
for arg in "$@"; do
  case "$arg" in
    -FE*) outdir="${arg#-FE}" ;;
    -o*) outname="${arg#-o}" ;;
  esac
done
mkdir -p "$outdir"
cat > "$outdir/$outname" <<'NATIVE'
#!/usr/bin/env bash
read -r input || exit 2
[[ "$input" == 1000 ]] || exit 2
printf 'WASI-PROBE|ok|1000|500500\n'
NATIVE
chmod +x "$outdir/$outname"
FAKE

cat > "$tmp/bin/fake-fpc-wasi" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-iV" ]]; then echo '3.3.1-test-cross'; exit 0; fi
if [[ "${1:-}" == "-iVDW" ]]; then echo '3.3.1-test-cross build-id'; exit 0; fi
if [[ "${1:-}" == "-i" ]]; then echo 'WASI cross compiler fake'; exit 0; fi
printf '%s\n' "$*" >> "$ARG_LOG"
case "${FAKE_BUILD_MODE:-success}" in
  target-absent)
    echo "The Makefile doesn't support target wasm32-wasip1" >&2
    exit 1
    ;;
  wrong-invocation)
    echo 'Illegal parameter: -Twasip1' >&2
    exit 1
    ;;
  build-failed)
    echo 'cannot find wasi sysroot linker' >&2
    exit 1
    ;;
  success)
    [[ " $* " == *' -Pwasm32 '* ]] || { echo 'missing -Pwasm32' >&2; exit 9; }
    [[ " $* " == *' -Twasip1 '* ]] || { echo 'missing -Twasip1' >&2; exit 9; }
    outdir='.'
    outname='a.out'
    for arg in "$@"; do
      case "$arg" in
        -FE*) outdir="${arg#-FE}" ;;
        -o*) outname="${arg#-o}" ;;
      esac
    done
    mkdir -p "$outdir"
    printf '\000asm\001\000\000\000' > "$outdir/$outname"
    ;;
  *) echo "unknown fake build mode: $FAKE_BUILD_MODE" >&2; exit 10 ;;
esac
FAKE

cat > "$tmp/bin/fake-wasmtime" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == '--version' ]]; then echo "${FAKE_WASMTIME_VERSION:-wasmtime 51.0.0}"; exit 0; fi
[[ "${1:-}" == run ]] || exit 11
read -r input || exit 2
[[ "$input" == 1000 ]] || exit 2
case "${FAKE_RUN_MODE:-parity}" in
  parity) printf 'WASI-PROBE|ok|1000|500500\n' ;;
  mismatch) printf 'WASI-PROBE|ok|1000|500499\n' ;;
  runtime-failed) echo 'runtime trap' >&2; exit 7 ;;
  *) echo "unknown fake run mode: $FAKE_RUN_MODE" >&2; exit 12 ;;
esac
FAKE
chmod +x "$tmp/bin/"fake-*

fail() { echo "FAIL: $*" >&2; exit 1; }
assert_file_has() { grep -Fq -- "$2" "$1" || fail "$1 does not contain: $2"; }

run_case() {
  local name="$1" expected="$2" expected_rc="$3" build_mode="$4" run_mode="$5" runtime_version="$6"
  local out="$tmp/out-$name" arg_log="$tmp/args-$name" host_arg_log="$tmp/host-args-$name"
  mkdir -p "$out"
  : > "$arg_log"
  : > "$host_arg_log"
  set +e
  PATH="$tmp/bin:$PATH" \
    FPC_HOST_BIN="$tmp/bin/fake-fpc-host" \
    FPC_WASI_BIN="$tmp/bin/fake-fpc-wasi" \
    WASMTIME_BIN="$tmp/bin/fake-wasmtime" \
    WASI_PROBE_OUT="$out" \
    ARG_LOG="$arg_log" \
    HOST_ARG_LOG="$host_arg_log" \
    FAKE_BUILD_MODE="$build_mode" \
    FAKE_RUN_MODE="$run_mode" \
    FAKE_WASMTIME_VERSION="$runtime_version" \
    WASMTIME_EXPECTED_VERSION=51.0.0 \
    bash "$probe" > "$tmp/$name.stdout" 2> "$tmp/$name.stderr"
  local rc=$?
  set -e
  [[ "$rc" -eq "$expected_rc" ]] || fail "$name: expected exit $expected_rc, got $rc"
  assert_file_has "$out/verdict.env" "result=$expected"
  if [[ "$build_mode" == success ]]; then
    assert_file_has "$out/summary.env" 'artifact_bytes=8'
    assert_file_has "$out/summary.env" 'artifact_sha256='
    test -s "$out/wasi-build.command" || fail "$name: missing recorded compiler command"
    assert_file_has "$arg_log" '-Pwasm32'
    assert_file_has "$arg_log" '-Twasip1'
    assert_file_has "$host_arg_log" '-owasi-probe-native'
    if grep -Fq -- '-Pwasm32' "$host_arg_log" || grep -Fq -- '-Twasip1' "$host_arg_log"; then
      fail "$name: native host compiler was incorrectly used for the WASI command"
    fi
  fi
  echo "ok $name ($expected, exit $rc)"
}

run_case target-absent target-absent 0 target-absent parity 'wasmtime 51.0.0'
out="$tmp/out-bad-flags"
mkdir -p "$out"
set +e
PATH="$tmp/bin:$PATH" FPC_HOST_BIN="$tmp/bin/fake-fpc-host" FPC_WASI_BIN="$tmp/bin/fake-fpc-wasi" \
  FPC_WASI_FLAGS='-Twasm32-wasi' WASI_PROBE_OUT="$out" \
  bash "$probe" > "$tmp/bad-flags.stdout" 2> "$tmp/bad-flags.stderr"
rc=$?
set -e
[[ "$rc" -eq 1 ]] || fail "bad FPC flags: expected exit 1, got $rc"
assert_file_has "$out/verdict.env" 'result=wrong-invocation'
assert_file_has "$out/verdict.env" 'FPC-requires--Pwasm32-and--Twasip1'
echo 'ok bad-flags (wrong-invocation, exit 1)'
run_case wrong-invocation wrong-invocation 1 wrong-invocation parity 'wasmtime 51.0.0'
run_case linker-missing not-verified 1 build-failed parity 'wasmtime 51.0.0'
run_case parity parity 0 success parity 'wasmtime 51.0.0'
run_case mismatch mismatch 1 success mismatch 'wasmtime 51.0.0'
run_case runtime-failed not-verified 1 success runtime-failed 'wasmtime 51.0.0'
run_case wrong-runtime not-verified 1 success parity 'wasmtime 27.0.0'

# No runtime installed is a not-verified result, never target-absent.
out="$tmp/out-no-runtime"
mkdir -p "$out"
set +e
PATH="$tmp/bin:/usr/bin:/bin" \
  FPC_HOST_BIN="$tmp/bin/fake-fpc-host" \
  FPC_WASI_BIN="$tmp/bin/fake-fpc-wasi" \
  WASMTIME_BIN="$tmp/bin/missing-wasmtime" \
  WASI_PROBE_OUT="$out" \
  ARG_LOG="$tmp/args-no-runtime" \
  HOST_ARG_LOG="$tmp/host-args-no-runtime" \
  FAKE_BUILD_MODE=success \
  bash "$probe" > "$tmp/no-runtime.stdout" 2> "$tmp/no-runtime.stderr"
rc=$?
set -e
[[ "$rc" -eq 1 ]] || fail "missing runtime: expected exit 1, got $rc"
assert_file_has "$out/verdict.env" 'result=not-verified'
assert_file_has "$out/verdict.env" 'reason=wasmtime-not-found'
echo 'ok no-runtime (not-verified, exit 1)'

echo 'All fake WASI probe tests passed.'
