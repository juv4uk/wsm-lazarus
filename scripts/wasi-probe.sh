#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# FPC WASI Preview 1 probe. A target is tested with the FPC CPU/OS selectors,
# not a clang-style target triple. Native and WASI compilers are separate.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${WASI_PROBE_OUT:-${root}/evidence/wasi-target-probe}"
mkdir -p "$out"

host_bin="${FPC_HOST_BIN:-fpc}"
wasi_bin="${FPC_WASI_BIN:-$host_bin}"
wasmtime_bin="${WASMTIME_BIN:-wasmtime}"
expected_wasmtime="${WASMTIME_EXPECTED_VERSION:-51.0.0}"
expected_host_version="${FPC_HOST_EXPECTED_VERSION:-}"
expected_wasi_build_id="${FPC_WASI_EXPECTED_BUILD_ID:-}"
wasi_flags="${FPC_WASI_FLAGS:--Pwasm32 -Twasip1}"
read -r -a wasi_args <<< "$wasi_flags"

has_cpu_selector=false
has_os_selector=false
for arg in "${wasi_args[@]}"; do
  [[ "$arg" == "-Pwasm32" ]] && has_cpu_selector=true
  [[ "$arg" == "-Twasip1" ]] && has_os_selector=true
done

write_verdict() {
  local result="$1"
  shift
  {
    printf 'result=%s\n' "$result"
    printf '%s\n' "$@"
  } > "$out/verdict.env"
  cat "$out/verdict.env"
}


if [ "$has_cpu_selector" != true ] || [ "$has_os_selector" != true ]; then
  write_verdict "wrong-invocation" "reason=FPC-requires--Pwasm32-and--Twasip1" \
    "wasi_flags=$wasi_flags"
  exit 1
fi

if ! command -v "$host_bin" >/dev/null 2>&1; then
  write_verdict "not-verified" "reason=host-compiler-not-found" "host_compiler=$host_bin"
  exit 1
fi
if ! command -v "$wasi_bin" >/dev/null 2>&1; then
  write_verdict "not-verified" "reason=wasi-compiler-not-found" "wasi_compiler=$wasi_bin"
  exit 1
fi

host_version="$("$host_bin" -iV 2>&1)" || {
  write_verdict "not-verified" "reason=host-compiler-version-query-failed" "host_compiler=$host_bin"
  exit 1
}
wasi_version="$("$wasi_bin" -iV 2>&1)" || {
  write_verdict "not-verified" "reason=wasi-compiler-version-query-failed" "wasi_compiler=$wasi_bin"
  exit 1
}
printf '%s\n' "$host_version" > "$out/host-compiler.version"
printf '%s\n' "$wasi_version" > "$out/wasi-compiler.version"
"$host_bin" -i > "$out/host-compiler.info" 2>&1 || true
"$wasi_bin" -i > "$out/wasi-compiler.info" 2>&1 || true
if wasi_build_id="$("$wasi_bin" -iVDW 2>&1)"; then
  printf '%s\n' "$wasi_build_id" > "$out/wasi-compiler.build-id"
else
  wasi_build_id="unavailable"
  printf '%s\n' "$wasi_build_id" > "$out/wasi-compiler.build-id"
  if [ -n "$expected_wasi_build_id" ]; then
    write_verdict "not-verified" "reason=wasi-compiler-build-id-query-failed" "wasi_compiler=$wasi_bin"
    exit 1
  fi
fi
if [ -n "$expected_host_version" ] && [ "$host_version" != "$expected_host_version" ]; then
  write_verdict "not-verified" "reason=unexpected-host-compiler-version" \
    "expected_host_version=$expected_host_version" "observed_host_version=$host_version"
  exit 1
fi
if [ -n "$expected_wasi_build_id" ] && [[ "$wasi_build_id" != *"$expected_wasi_build_id"* ]]; then
  write_verdict "not-verified" "reason=unexpected-wasi-compiler-build-id" \
    "expected_wasi_build_id=$expected_wasi_build_id" "observed_wasi_build_id=$wasi_build_id"
  exit 1
fi
printf 'host_compiler=%s\nhost_version=%s\nwasi_compiler=%s\nwasi_version=%s\nwasi_flags=%s\nsource_sha=%s\n' \
  "$host_bin" "$host_version" "$wasi_bin" "$wasi_version" "$wasi_flags" "${GITHUB_SHA:-unknown}" > "$out/summary.env"

# Build the native oracle with the host compiler only.
if ! "$host_bin" -O2 -Mobjfpc -Sh -FE"$out" -owasi-probe-native \
     "$root/wasi/probe.pas" > "$out/native-build.log" 2>&1; then
  write_verdict "not-verified" "reason=native-build-failed" "host_version=$host_version"
  exit 1
fi
native_bin="$out/wasi-probe-native"
if [ ! -x "$native_bin" ]; then
  write_verdict "not-verified" "reason=native-output-missing" "host_version=$host_version"
  exit 1
fi
set +e
printf '1000\n' | "$native_bin" > "$out/native.stdout" 2> "$out/native.stderr"
native_exit=$?
set -e
printf 'native_exit=%s\n' "$native_exit" >> "$out/summary.env"
if [ "$native_exit" -ne 0 ]; then
  write_verdict "not-verified" "reason=native-witness-failed" "native_exit=$native_exit"
  exit 1
fi

# FPC has separate CPU and OS selectors: -P selects CPU_TARGET, -T selects
# OS_TARGET. The current WASI Preview 1 pair is wasm32 / wasip1.
wasi_cmd=("$wasi_bin" "${wasi_args[@]}" -O2 -Mobjfpc -Sh -FE"$out" -owasi-probe.wasm "$root/wasi/probe.pas")
printf '%q ' "${wasi_cmd[@]}" > "$out/wasi-build.command"
printf '\n' >> "$out/wasi-build.command"
if ! "${wasi_cmd[@]}" > "$out/wasi-build.log" 2>&1; then
  if grep -Eiq 'Illegal parameter: -Twasip1|Unknown option.*-Twasip1|Invalid option.*-Twasip1' "$out/wasi-build.log"; then
    # The invocation was pre-validated against the documented FPC CPU/OS pair.
    # Refusal of this exact OS selector means this compiler build lacks wasip1.
    result="target-absent"
    reason="compiler-does-not-recognize-wasip1-os-target"
  elif grep -Eiq "does(n't| not) support target.*wasm32-wasip1|target.*wasip1.*not supported" "$out/wasi-build.log"; then
    result="target-absent"
    reason="compiler-reported-wasip1-target-absent"
  elif grep -Eiq 'Illegal parameter|Unknown option|Invalid option' "$out/wasi-build.log"; then
    result="wrong-invocation"
    reason="compiler-rejected-unexpected-command-line-option"
  else
    result="not-verified"
    reason="wasi-build-failed-for-unclassified-reason"
  fi
  write_verdict "$result" "reason=$reason" "host_version=$host_version" \
    "wasi_version=$wasi_version" "wasi_flags=$wasi_flags" "native_exit=$native_exit"
  if [ "$result" = "target-absent" ]; then
    exit 0
  fi
  exit 1
fi

wasi_module="$out/wasi-probe.wasm"
if [ ! -s "$wasi_module" ]; then
  write_verdict "not-verified" "reason=wasi-build-produced-no-module" "wasi_version=$wasi_version"
  exit 1
fi
artifact_bytes="$(stat -c '%s' "$wasi_module")"
artifact_sha256="$(sha256sum "$wasi_module" | awk '{print $1}')"
printf 'artifact_path=%s\nartifact_bytes=%s\nartifact_sha256=%s\n' \
  "$wasi_module" "$artifact_bytes" "$artifact_sha256" >> "$out/summary.env"
if command -v "${WASM_OBJDUMP_BIN:-wasm-objdump}" >/dev/null 2>&1; then
  wasm_objdump="${WASM_OBJDUMP_BIN:-wasm-objdump}"
  printf '%q -x %q\n' "$wasm_objdump" "$wasi_module" > "$out/wasm-imports.command"
  "$wasm_objdump" -x "$wasi_module" > "$out/wasm-imports.txt" 2>&1 || \
    printf 'import_inventory=failed\n' > "$out/wasm-imports.status"
else
  printf 'import_inventory=unavailable (install wabt for wasm-objdump)\n' > "$out/wasm-imports.status"
fi

if ! command -v "$wasmtime_bin" >/dev/null 2>&1; then
  write_verdict "not-verified" "reason=wasmtime-not-found" "expected_wasmtime=$expected_wasmtime"
  exit 1
fi
runtime_version="$("$wasmtime_bin" --version 2>&1)" || {
  write_verdict "not-verified" "reason=wasmtime-version-query-failed"
  exit 1
}
printf '%s\n' "$runtime_version" > "$out/runtime.version"
if ! [[ "$runtime_version" =~ ^wasmtime[[:space:]]+${expected_wasmtime//./\\.}([[:space:]]|$) ]]; then
  write_verdict "not-verified" "reason=unexpected-wasmtime-version" \
    "expected_wasmtime=$expected_wasmtime" "observed_wasmtime=$runtime_version"
  exit 1
fi

set +e
printf '1000\n' | "$wasmtime_bin" run "$wasi_module" > "$out/wasi.stdout" 2> "$out/wasi.stderr"
wasi_exit=$?
set -e
printf 'wasi_exit=%s\n' "$wasi_exit" >> "$out/summary.env"
if [ "$wasi_exit" -ne 0 ]; then
  write_verdict "not-verified" "reason=wasmtime-execution-failed" \
    "wasmtime=$runtime_version" "native_exit=$native_exit" "wasi_exit=$wasi_exit"
  exit 1
fi

if [ "$wasi_exit" -eq "$native_exit" ] && cmp -s "$out/native.stdout" "$out/wasi.stdout"; then
  write_verdict "parity" "wasmtime=$runtime_version" "native_exit=$native_exit" \
    "wasi_exit=$wasi_exit" "stdout=byte-exact"
  exit 0
fi
write_verdict "mismatch" "wasmtime=$runtime_version" "native_exit=$native_exit" \
  "wasi_exit=$wasi_exit" "stdout=byte-mismatch"
exit 1
