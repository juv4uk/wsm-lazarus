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
