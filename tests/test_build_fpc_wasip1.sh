#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Швидкі contract tests bootstrap script: лише контрольовані fake tools,
# без завантаження FPC або довгого cross-build.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
script="$root/scripts/build-fpc-wasip1.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
if bash -n "$script"; then
    printf 'ok   bootstrap shell syntax\n'
else
    printf 'FAIL bootstrap shell syntax\n' >&2
    exit 1
fi
note() { printf '%s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*" >&2; fail=$((fail + 1)); }

make_fake_path() {
    local destination="$1" include_as="$2"
    mkdir -p "$destination"
    for tool in bash dirname realpath printenv wc tr head mkdir mktemp mv cut cmp; do
        local resolved
        resolved="$(command -v "$tool")"
        ln -s "$resolved" "$destination/$tool"
    done
    for tool in curl tar make sha256sum; do
        cat > "$destination/$tool" <<'FAKE'
#!/bin/sh
exit 0
FAKE
        chmod +x "$destination/$tool"
    done
    cat > "$destination/fpc" <<'FAKE'
#!/bin/sh
if [ "$1" = "-iV" ]; then
    printf '3.2.2\n'
    exit 0
fi
exit 1
FAKE
    chmod +x "$destination/fpc"
    if [ "$include_as" = "yes" ]; then
        cat > "$destination/as" <<'FAKE'
#!/bin/sh
exit 0
FAKE
        chmod +x "$destination/as"
    fi
}

run_expect() {
    local label="$1" expected="$2"
    shift 2
    local actual=0
    set +e
    "$@" >"$tmp/out" 2>"$tmp/err"
    actual=$?
    set -e
    if [ "$actual" -ne "$expected" ]; then
        bad "$label: exit $actual, expected $expected"
        sed -n '1,12p' "$tmp/err" >&2 || true
    else
        note "ok   $label"
    fi
}

good_bin="$tmp/bin-good"
missing_as_bin="$tmp/bin-no-as"
make_fake_path "$good_bin" yes
make_fake_path "$missing_as_bin" no
mkdir -p "$tmp/home" "$tmp/source-parent" "$tmp/prefix-parent" "$tmp/evidence-parent"

# 1. Usage must be explicit.
run_expect "usage without command" 2 bash "$script"

# 2. Unknown options are not silently accepted.
run_expect "unknown option" 2 bash "$script" --frobnicate

# 3. Invalid or abbreviated source revisions fail before any toolchain action.
run_expect "invalid source revision" 2 env \
    PATH="$good_bin" HOME="$tmp/home" FPC_REVISION=abc \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$tmp/prefix-parent/prefix" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check
grep -q '40 lowercase hex' "$tmp/err" || bad "invalid source revision must name the 40-hex requirement"

# 4. A custom source commit requires its own independently pinned archive digest.
run_expect "custom source requires archive digest" 2 env \
    PATH="$good_bin" HOME="$tmp/home" FPC_REVISION=0123456789abcdef0123456789abcdef01234567 \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$tmp/prefix-parent/prefix" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check
grep -q 'without FPC_SOURCE_ARCHIVE_SHA256' "$tmp/err" || bad "custom source revision must require an archive digest"

# 5. A normal --check reports a pinned source and the exact cross-build recipe,
#    and never starts make.
run_expect "pinned prerequisite check" 0 env \
    PATH="$good_bin" HOME="$tmp/home" \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$tmp/prefix-parent/prefix" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check
grep -q '6b9f45334fc8dee59286ae778c693e36d7cb8271' "$tmp/out" || bad "default source commit must be pinned"
grep -q 'acc81b5153f5759d247b7f079c24cfc87865a70f7498d98af72ebc67fad0b3f6' "$tmp/out" || bad "default source archive digest must be pinned"
grep -q 'crossall -> crossinstall' "$tmp/out" || bad "the plan must name crossall -> crossinstall"
grep -q -- '--check: prerequisites' "$tmp/out" || bad "--check must state that it did not build"

check_overlap_case() {
    local label="$1" source_path="$2" prefix_path="$3" evidence_path="$4"
    run_expect "$label" 2 env \
        PATH="$good_bin" HOME="$tmp/home" \
        FPC_SOURCE_DIR="$source_path" \
        FPC_WASM_PREFIX="$prefix_path" \
        FPC_WASM_EVIDENCE_DIR="$evidence_path" \
        bash "$script" --check
    grep -q 'overlapping source, prefix, and evidence paths' "$tmp/err" || bad "$label must explain path overlap"
}

# 6. Every pair of paths rejects both parent/child directions, not just equality.
mkdir -p "$tmp/overlap"
check_overlap_case "source inside prefix refused" \
    "$tmp/overlap/a/source" "$tmp/overlap/a" "$tmp/overlap/evidence-a"
check_overlap_case "prefix inside source refused" \
    "$tmp/overlap/b" "$tmp/overlap/b/prefix" "$tmp/overlap/evidence-b"
check_overlap_case "evidence inside prefix refused" \
    "$tmp/overlap/c/source" "$tmp/overlap/c" "$tmp/overlap/c/evidence"
check_overlap_case "prefix inside evidence refused" \
    "$tmp/overlap/d/source" "$tmp/overlap/d/prefix" "$tmp/overlap/d"
check_overlap_case "source inside evidence refused" \
    "$tmp/overlap/e/source" "$tmp/overlap/prefix-e" "$tmp/overlap/e"
check_overlap_case "evidence inside source refused" \
    "$tmp/overlap/f" "$tmp/overlap/prefix-f" "$tmp/overlap/f/evidence"
check_overlap_case "filesystem root cannot be a build path" \
    "$tmp/overlap/g/source" "/" "$tmp/overlap/g/evidence"
check_overlap_case "exact path equality refused" \
    "$tmp/overlap/equal" "$tmp/overlap/equal" "$tmp/overlap/evidence-equal"

# 7. Binutils is a required tool, not an optional warning.
run_expect "missing assembler" 1 env \
    PATH="$missing_as_bin" HOME="$tmp/home" \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$tmp/prefix-parent/prefix" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check
grep -q 'MISS as' "$tmp/out" || bad "missing as must be reported explicitly"

# 7. --probe preflight accepts only the exact Wasmtime version.
cat > "$good_bin/wasmtime" <<'FAKE'
#!/bin/sh
if [ "$1" = "--version" ]; then
    printf 'wasmtime 51.0.0\n'
    exit 0
fi
exit 1
FAKE
chmod +x "$good_bin/wasmtime"
run_expect "exact Wasmtime 51 probe preflight" 0 env \
    PATH="$good_bin" HOME="$tmp/home" WASMTIME_BIN="$good_bin/wasmtime" \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$tmp/prefix-parent/prefix" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check --probe
grep -q 'runtime:.*wasmtime 51.0.0' "$tmp/out" || bad "probe plan must record exact Wasmtime 51.0.0"

cat > "$good_bin/wasmtime-wrong" <<'FAKE'
#!/bin/sh
printf 'wasmtime 51x0x0\n'
FAKE
chmod +x "$good_bin/wasmtime-wrong"
run_expect "wrong Wasmtime version refused" 1 env \
    PATH="$good_bin" HOME="$tmp/home" WASMTIME_BIN="$good_bin/wasmtime-wrong" \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$tmp/prefix-parent/prefix" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check --probe
grep -q 'MISS wasmtime' "$tmp/out" || bad "wrong Wasmtime version must be a preflight failure"

# 8. Refuse any generated output path inside the source checkout.
run_expect "repository output path refused" 2 env \
    PATH="$good_bin" HOME="$tmp/home" \
    FPC_SOURCE_DIR="$tmp/source-parent/source" \
    FPC_WASM_PREFIX="$root" \
    FPC_WASM_EVIDENCE_DIR="$tmp/evidence-parent/evidence" \
    bash "$script" --check
grep -q 'inside Git checkout' "$tmp/err" || bad "repository path refusal must name the reason"

# 9. Static recipe invariants: archive digest is checked before extraction,
#    crossall/crossinstall are used, and runtime smoke is not called parity.
grep -Fq 'curl --fail --location' "$script" || bad "source archive download must fail closed"
grep -Fq 'observed_archive_sha' "$script" || bad "source archive digest must be checked"
grep -Fq 'make -C "$source_real" crossall' "$script" || bad "build must use crossall"
grep -Fq 'make -C "$source_real" crossinstall' "$script" || bad "install must use crossinstall"
if grep -Fq 'clean all' "$script"; then bad "old clean all recipe must be absent"; fi
if grep -Fq 'git clone' "$script"; then bad "build must use the pinned source archive, not a moving Git clone"; fi
grep -Fq 'result=runtime-smoke' "$script" || bad "probe must be labelled runtime-smoke"
if grep -Fq 'result=parity' "$script"; then bad "runtime smoke must never be labelled parity"; fi

if [ "$fail" -ne 0 ]; then
    printf '\nFPC WASIp1 bootstrap contract: %d failure(s)\n' "$fail" >&2
    exit 1
fi
note "FPC WASIp1 bootstrap contract: all checks passed"


# 10. Exercise the complete build/probe control flow with fake tools.
# The archive bytes are real and SHA-256-checked; fake tar/make/compiler/runtime
# keep this test fast and offline. This is contract coverage, not FPC evidence.
fake_revision="0123456789abcdef0123456789abcdef01234567"
fake_archive="$tmp/fpc-wasi-source-fixture.tar.gz"
printf 'controlled source archive fixture\n' > "$fake_archive"
fake_archive_sha="$(sha256sum "$fake_archive" | cut -d' ' -f1)"

integration_bin="$tmp/bin-build-integration"
cp -a "$good_bin" "$integration_bin"
for tool in cp cat chmod sha256sum; do
    rm -f "$integration_bin/$tool"
    ln -s "$(command -v "$tool")" "$integration_bin/$tool"
done

cat > "$integration_bin/curl" <<'FAKE'
#!/bin/sh
set -eu
output=""
while [ "$#" -gt 0 ]; do
    if [ "$1" = "--output" ]; then
        shift
        output="${1:?missing --output path}"
    fi
    shift
done
[ -n "$output" ] || exit 64
cp "$FAKE_SOURCE_ARCHIVE" "$output"
FAKE
chmod +x "$integration_bin/curl"

cat > "$integration_bin/tar" <<'FAKE'
#!/bin/sh
set -eu
[ "${1:-}" = "-xzf" ] || exit 64
[ -f "${2:-}" ] || exit 64
[ "${3:-}" = "-C" ] || exit 64
destination="${4:?missing extraction directory}"
mkdir -p "$destination/source-$FAKE_REVISION"
printf 'fixture source tree\n' > "$destination/source-$FAKE_REVISION/Makefile"
FAKE
chmod +x "$integration_bin/tar"

cat > "$integration_bin/make" <<'FAKE'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$FAKE_MAKE_LOG"
[ "${1:-}" = "-C" ] || exit 64
[ -f "${2:?missing source directory}/Makefile" ] || exit 65
case "${3:-}" in
    crossall)
        exit 0
        ;;
    crossinstall)
        prefix=""
        for argument in "$@"; do
            case "$argument" in
                INSTALL_PREFIX=*) prefix="${argument#INSTALL_PREFIX=}" ;;
            esac
        done
        [ -n "$prefix" ] || exit 66
        mkdir -p "$prefix/lib/fpc/3.3.1"
        cat > "$prefix/lib/fpc/3.3.1/ppcrosswasm32" <<'FPC'
#!/bin/sh
set -eu
if [ "${1:-}" = "-iV" ]; then
    printf '3.3.1.20261127\n'
    exit 0
fi
output=""
has_wasip1=0
for argument in "$@"; do
    case "$argument" in
        -o*) output="${argument#-o}" ;;
        -Twasip1) has_wasip1=1 ;;
    esac
done
[ "$has_wasip1" -eq 1 ] && [ -n "$output" ] || exit 67
printf 'fake wasm module\n' > "$output"
FPC
        chmod +x "$prefix/lib/fpc/3.3.1/ppcrosswasm32"
        ;;
    *)
        exit 68
        ;;
esac
FAKE
chmod +x "$integration_bin/make"

cat > "$integration_bin/wasmtime" <<'FAKE'
#!/bin/sh
set -eu
if [ "${1:-}" = "--version" ]; then
    printf 'wasmtime 51.0.0\n'
    exit 0
fi
if [ "${1:-}" = "run" ] && [ -s "${2:-}" ]; then
    if [ "${FAKE_WASMTIME_MODE:-ok}" = "mismatch" ]; then
        printf 'WASI-PROBE|wrong|0|0\n'
    else
        printf 'WASI-PROBE|ok|1000|500500\n'
    fi
    exit 0
fi
exit 69
FAKE
chmod +x "$integration_bin/wasmtime"

integration="$tmp/fpc-wasi-integration"
mkdir -p "$integration"
run_expect "fake source-to-WASM build and runtime smoke" 0 env \
    PATH="$integration_bin" HOME="$integration/home" \
    FPC_REVISION="$fake_revision" \
    FPC_SOURCE_ARCHIVE_SHA256="$fake_archive_sha" \
    FPC_SOURCE_ARCHIVE_URL="https://fixture.invalid/source.tar.gz" \
    FPC_SOURCE_DIR="$integration/source" \
    FPC_WASM_PREFIX="$integration/prefix" \
    FPC_WASM_EVIDENCE_DIR="$integration/evidence" \
    FAKE_SOURCE_ARCHIVE="$fake_archive" \
    FAKE_REVISION="$fake_revision" \
    FAKE_MAKE_LOG="$integration/make.log" \
    WASMTIME_BIN="$integration_bin/wasmtime" \
    bash "$script" --build --probe

probe_receipts=("$integration/evidence"/fpc-wasip1-"$fake_revision".*/build.env)
if [ -f "${probe_receipts[0]:-}" ]; then
    probe_receipt="${probe_receipts[0]}"
    grep -Fq "source_commit=$fake_revision" "$probe_receipt" || bad "runtime-smoke receipt must record exact source commit"
    grep -Fq "source_archive_sha256=$fake_archive_sha" "$probe_receipt" || bad "runtime-smoke receipt must record verified archive digest"
    grep -Fq 'cross_compiler_version=3.3.1.20261127' "$probe_receipt" || bad "runtime-smoke receipt must record cross compiler version"
    grep -Fq 'runtime=wasmtime 51.0.0' "$probe_receipt" || bad "runtime-smoke receipt must record exact runtime version"
    grep -Fq 'result=runtime-smoke' "$probe_receipt" || bad "successful guest run must be labeled runtime-smoke"
    probe_artifacts=("${probe_receipt%/build.env}"/hello.wasm)
    [ -s "${probe_artifacts[0]}" ] || bad "runtime-smoke must leave a non-empty WASM artifact in evidence"
else
    bad "fake build must create a build.env receipt"
fi
grep -Fq 'crossall OS_TARGET=wasip1 CPU_TARGET=wasm32 BINUTILSPREFIX= OPT=-O-' "$integration/make.log" || bad "fake build must invoke the pinned crossall target tuple"
grep -Fq 'crossinstall OS_TARGET=wasip1 CPU_TARGET=wasm32 BINUTILSPREFIX=' "$integration/make.log" || bad "fake build must invoke crossinstall after crossall"

# Build-only must not claim a runtime result.
build_only="$tmp/fpc-wasi-build-only"
mkdir -p "$build_only"
run_expect "fake compiler build without guest runtime" 0 env \
    PATH="$integration_bin" HOME="$build_only/home" \
    FPC_REVISION="$fake_revision" \
    FPC_SOURCE_ARCHIVE_SHA256="$fake_archive_sha" \
    FPC_SOURCE_ARCHIVE_URL="https://fixture.invalid/source.tar.gz" \
    FPC_SOURCE_DIR="$build_only/source" \
    FPC_WASM_PREFIX="$build_only/prefix" \
    FPC_WASM_EVIDENCE_DIR="$build_only/evidence" \
    FAKE_SOURCE_ARCHIVE="$fake_archive" \
    FAKE_REVISION="$fake_revision" \
    FAKE_MAKE_LOG="$build_only/make.log" \
    bash "$script" --build
build_receipts=("${build_only}/evidence"/fpc-wasip1-"$fake_revision".*/build.env)
if [ -f "${build_receipts[0]:-}" ]; then
    grep -Fq 'runtime=not-run' "${build_receipts[0]}" || bad "build-only receipt must say runtime=not-run"
    grep -Fq 'result=compiler-built-not-run' "${build_receipts[0]}" || bad "build-only must not claim runtime smoke or parity"
else
    bad "build-only must create a build.env receipt"
fi

# A guest-output mismatch is a real smoke failure, even when guest exit is zero.
mismatch="$tmp/fpc-wasi-smoke-mismatch"
mkdir -p "$mismatch"
run_expect "fake runtime stdout mismatch refused" 1 env \
    PATH="$integration_bin" HOME="$mismatch/home" \
    FPC_REVISION="$fake_revision" \
    FPC_SOURCE_ARCHIVE_SHA256="$fake_archive_sha" \
    FPC_SOURCE_ARCHIVE_URL="https://fixture.invalid/source.tar.gz" \
    FPC_SOURCE_DIR="$mismatch/source" \
    FPC_WASM_PREFIX="$mismatch/prefix" \
    FPC_WASM_EVIDENCE_DIR="$mismatch/evidence" \
    FAKE_SOURCE_ARCHIVE="$fake_archive" \
    FAKE_REVISION="$fake_revision" \
    FAKE_MAKE_LOG="$mismatch/make.log" \
    FAKE_WASMTIME_MODE=mismatch \
    WASMTIME_BIN="$integration_bin/wasmtime" \
    bash "$script" --build --probe
mismatch_receipts=("${mismatch}/evidence"/fpc-wasip1-"$fake_revision".*/build.env)
if [ -f "${mismatch_receipts[0]:-}" ]; then
    grep -Fq 'guest_exit=0' "${mismatch_receipts[0]}" || bad "stdout mismatch receipt must preserve guest exit code"
    grep -Fq 'result=runtime-smoke-mismatch' "${mismatch_receipts[0]}" || bad "stdout mismatch must be labeled runtime-smoke-mismatch"
else
    bad "runtime mismatch must leave an evidence receipt"
fi
