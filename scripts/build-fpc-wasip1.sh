#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Відтворювано зібрати FPC 3.3.1 cross compiler для wasm32-wasip1.
#
# Використання:
#   bash scripts/build-fpc-wasip1.sh --check
#   bash scripts/build-fpc-wasip1.sh --check --probe
#   bash scripts/build-fpc-wasip1.sh --build
#   bash scripts/build-fpc-wasip1.sh --build --probe
#
# --probe виконує runtime smoke фіксованої hello-програми.
# Це НЕ native parity: native FPC oracle тут не компілюється і не запускається.
#
# Source commit і archive SHA звірені з FreeBSD lang/fpc-wasip1-devel.
# Cross-build recipe: PP=fpc, CPU_TARGET=wasm32, OS_TARGET=wasip1,
# crossall -> crossinstall.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
default_revision="6b9f45334fc8dee59286ae778c693e36d7cb8271"
default_archive_sha256="acc81b5153f5759d247b7f079c24cfc87865a70f7498d98af72ebc67fad0b3f6"
pinned_revision="$(printenv FPC_REVISION 2>/dev/null || true)"
if [ -z "$pinned_revision" ]; then pinned_revision="$default_revision"; fi
archive_sha256="$(printenv FPC_SOURCE_ARCHIVE_SHA256 2>/dev/null || true)"

prefix="$(printenv FPC_WASM_PREFIX 2>/dev/null || true)"
if [ -z "$prefix" ]; then prefix="$HOME/fpcwasm"; fi
source_dir="$(printenv FPC_SOURCE_DIR 2>/dev/null || true)"
if [ -z "$source_dir" ]; then source_dir="$HOME/fpc-source-$pinned_revision"; fi
evidence_root="$(printenv FPC_WASM_EVIDENCE_DIR 2>/dev/null || true)"
if [ -z "$evidence_root" ]; then evidence_root="$HOME/fpcwasm-evidence"; fi
source_url="$(printenv FPC_SOURCE_ARCHIVE_URL 2>/dev/null || true)"
if [ -z "$source_url" ]; then
    source_url="https://gitlab.com/freepascal.org/fpc/source/-/archive/$pinned_revision/source-$pinned_revision.tar.gz"
fi
wasmtime_override="$(printenv WASMTIME_BIN 2>/dev/null || true)"
if [ -n "$wasmtime_override" ]; then
    case "$wasmtime_override" in
        */*) wasmtime_bin="$wasmtime_override" ;;
        *) wasmtime_bin="$(command -v "$wasmtime_override" 2>/dev/null || true)" ;;
    esac
else
    wasmtime_bin="$(command -v wasmtime 2>/dev/null || true)"
fi
expected_bootstrap="$(printenv FPC_BOOTSTRAP_VERSION 2>/dev/null || true)"
if [ -z "$expected_bootstrap" ]; then expected_bootstrap="3.2.2"; fi

do_check=0
do_build=0
do_probe=0
for argument in "$@"; do
    case "$argument" in
        --check) do_check=1 ;;
        --build) do_build=1 ;;
        --probe) do_probe=1 ;;
        -h|--help)
            sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            printf 'unknown argument: %s\n' "$argument" >&2
            exit 2
            ;;
    esac
done

if [ "$do_check" -eq "$do_build" ]; then
    printf 'choose exactly one: --check or --build\n' >&2
    exit 2
fi

case "$pinned_revision" in
    *[!0-9a-f]*|'')
        printf 'refusing invalid FPC_REVISION: expected 40 lowercase hex characters\n' >&2
        exit 2
        ;;
esac
revision_length="$(printf '%s' "$pinned_revision" | wc -c | tr -d ' ')"
if [ "$revision_length" -ne 40 ]; then
    printf 'refusing invalid FPC_REVISION: expected 40 lowercase hex characters\n' >&2
    exit 2
fi
if [ -z "$archive_sha256" ]; then
    if [ "$pinned_revision" != "$default_revision" ]; then
        printf 'refusing custom FPC_REVISION without FPC_SOURCE_ARCHIVE_SHA256\n' >&2
        exit 2
    fi
    archive_sha256="$default_archive_sha256"
fi
case "$archive_sha256" in
    *[!0-9a-f]*|'')
        printf 'refusing invalid FPC_SOURCE_ARCHIVE_SHA256: expected 64 lowercase hex characters\n' >&2
        exit 2
        ;;
esac
archive_sha_length="$(printf '%s' "$archive_sha256" | wc -c | tr -d ' ')"
if [ "$archive_sha_length" -ne 64 ]; then
    printf 'refusing invalid FPC_SOURCE_ARCHIVE_SHA256: expected 64 lowercase hex characters\n' >&2
    exit 2
fi

resolve_path() { realpath -m "$1"; }
root_real="$(resolve_path "$root")"
prefix_real="$(resolve_path "$prefix")"
source_real="$(resolve_path "$source_dir")"
evidence_root_real="$(resolve_path "$evidence_root")"
for candidate in "$prefix_real" "$source_real" "$evidence_root_real"; do
    case "$candidate/" in
        "$root_real/"*)
            printf 'refusing generated output/source path inside Git checkout: %s\n' "$candidate" >&2
            exit 2
            ;;
    esac
done
path_contains_or_equals() {
    local parent="$1"
    local child="$2"
    if [ "$parent" = "/" ]; then return 0; fi
    case "$child" in
        "$parent"|"$parent"/*) return 0 ;;
    esac
    return 1
}
paths_overlap() {
    path_contains_or_equals "$1" "$2" || path_contains_or_equals "$2" "$1"
}
if paths_overlap "$source_real" "$prefix_real" || paths_overlap "$source_real" "$evidence_root_real" || paths_overlap "$prefix_real" "$evidence_root_real"; then
    printf 'refusing overlapping source, prefix, and evidence paths\n' >&2
    exit 2
fi

missing=0
require() {
    if command -v "$1" >/dev/null 2>&1; then
        printf 'ok   %-12s %s\n' "$1" "$(command -v "$1")"
    else
        printf 'MISS %-12s required for this operation\n' "$1"
        missing=$((missing + 1))
    fi
}

printf '== prerequisites ==\n'
require curl
require tar
require make
require fpc
require as
require realpath
require sha256sum
require dirname
require mkdir
require mktemp
require mv
require wc
require tr
require cut
if [ "$do_probe" -eq 1 ]; then
    require head
    require cmp
fi
bootstrap_fpc="$(command -v fpc 2>/dev/null || true)"
bootstrap_version="unavailable"
if [ -n "$bootstrap_fpc" ]; then
    bootstrap_version="$("$bootstrap_fpc" -iV 2>/dev/null || echo unknown)"
    printf '     bootstrap FPC %s (expected %s; host PP=, not target compiler)\n' "$bootstrap_version" "$expected_bootstrap"
    if [ "$bootstrap_version" != "$expected_bootstrap" ]; then
        printf 'MISS fpc-version  expected bootstrap %s, got %s\n' "$expected_bootstrap" "$bootstrap_version"
        missing=$((missing + 1))
    fi
fi

wasmtime_version_line=""
if [ "$do_probe" -eq 1 ]; then
    if [ -z "$wasmtime_bin" ] || [ ! -x "$wasmtime_bin" ]; then
        printf 'MISS wasmtime     required for --probe (exact version 51.0.0)\n'
        missing=$((missing + 1))
    else
        wasmtime_version_line="$("$wasmtime_bin" --version 2>/dev/null | head -n 1 || true)"
        case "$wasmtime_version_line" in
            "wasmtime 51.0.0"|"wasmtime-cli 51.0.0")
                printf 'ok   wasmtime     %s\n' "$wasmtime_version_line"
                ;;
            *)
                printf 'MISS wasmtime     expected 51.0.0, got: %s\n' "$wasmtime_version_line"
                missing=$((missing + 1))
                ;;
        esac
    fi
fi

printf '\n== pinned build plan ==\n'
printf 'source commit:    %s\n' "$pinned_revision"
printf 'source archive:   %s\n' "$source_url"
printf 'archive SHA-256:  %s\n' "$archive_sha256"
printf 'bootstrap FPC:    %s (%s)\n' "$bootstrap_version" "$bootstrap_fpc"
printf 'target:           CPU_TARGET=wasm32 OS_TARGET=wasip1\n'
printf 'build recipe:     crossall -> crossinstall\n'
printf 'source directory: %s\n' "$source_real"
printf 'install prefix:   %s\n' "$prefix_real"
printf 'evidence output:  %s\n' "$evidence_root_real"
if [ "$do_probe" -eq 1 ]; then printf 'runtime:          %s\n' "$wasmtime_version_line"; fi

if [ "$missing" -ne 0 ]; then
    printf '\nprerequisite check failed: %d missing or incompatible tool(s)\n' "$missing" >&2
    exit 1
fi
if [ "$do_check" -eq 1 ]; then
    printf '\n--check: prerequisites and pinned plan verified; no download or build was started\n'
    exit 0
fi
if [ -e "$source_real" ]; then
    printf 'refusing existing source directory; choose a fresh FPC_SOURCE_DIR: %s\n' "$source_real" >&2
    exit 1
fi
if [ -e "$prefix_real" ] && [ ! -d "$prefix_real" ]; then
    printf 'refusing non-directory install prefix: %s\n' "$prefix_real" >&2
    exit 1
fi

mkdir -p "$(dirname "$source_real")" "$prefix_real" "$evidence_root_real"
evidence_dir="$(mktemp -d "$evidence_root_real/fpc-wasip1-$pinned_revision.XXXXXX")"
archive="$evidence_dir/source-$pinned_revision.tar.gz"
stage="$evidence_dir/extract"
mkdir -p "$stage"

printf '\n== download pinned source archive ==\n'
curl --fail --location --retry 3 --retry-delay 2 --connect-timeout 30 \
    "$source_url" --output "$archive"
observed_archive_sha="$(sha256sum "$archive" | cut -d' ' -f1)"
if [ "$observed_archive_sha" != "$archive_sha256" ]; then
    printf 'source archive digest mismatch: expected %s got %s\n' "$archive_sha256" "$observed_archive_sha" >&2
    exit 1
fi
archive_bytes="$(wc -c < "$archive" | tr -d ' ')"
printf 'archive_bytes=%s\narchive_sha256=%s\n' "$archive_bytes" "$observed_archive_sha"

tar -xzf "$archive" -C "$stage"
extracted_source="$stage/source-$pinned_revision"
if [ ! -d "$extracted_source" ]; then
    printf 'expected archive root not found: %s\n' "$extracted_source" >&2
    exit 1
fi
mv "$extracted_source" "$source_real"
printf 'source archive extracted to %s\n' "$source_real"

printf '\n== cross compiler build ==\n'
make -C "$source_real" crossall \
    OS_TARGET=wasip1 CPU_TARGET=wasm32 BINUTILSPREFIX= OPT="-O-" PP="$bootstrap_fpc"

printf '\n== cross compiler install ==\n'
make -C "$source_real" crossinstall \
    OS_TARGET=wasip1 CPU_TARGET=wasm32 BINUTILSPREFIX= \
    INSTALL_PREFIX="$prefix_real" PP="$bootstrap_fpc"

cross_compiler="$prefix_real/lib/fpc/3.3.1/ppcrosswasm32"
if [ ! -x "$cross_compiler" ]; then
    printf 'expected cross compiler not found or not executable: %s\n' "$cross_compiler" >&2
    exit 1
fi
cross_compiler_version="$("$cross_compiler" -iV 2>/dev/null || true)"
case "$cross_compiler_version" in
    3.3.1*) : ;;
    *)
        printf 'unexpected cross compiler version: %s (expected 3.3.1.x)\n' "$cross_compiler_version" >&2
        exit 1
        ;;
esac

{
    printf 'source_commit=%s\n' "$pinned_revision"
    printf 'source_archive_url=%s\n' "$source_url"
    printf 'source_archive_sha256=%s\n' "$observed_archive_sha"
    printf 'source_archive_bytes=%s\n' "$archive_bytes"
    printf 'bootstrap_version=%s\n' "$bootstrap_version"
    printf 'cross_compiler_version=%s\n' "$cross_compiler_version"
    printf 'cross_compiler=%s\n' "$cross_compiler"
    printf 'cpu_target=wasm32\n'
    printf 'os_target=wasip1\n'
    printf 'build_recipe=crossall,crossinstall\n'
    printf 'runtime=not-run\n'
    printf 'result=compiler-built-not-run\n'
} > "$evidence_dir/build.env"

if [ "$do_probe" -eq 0 ]; then
    printf 'cross compiler built and installed; no guest runtime was requested\n'
    printf 'evidence=%s\n' "$evidence_dir/build.env"
    exit 0
fi

printf '\n== compile and run runtime-smoke program ==\n'
cat > "$evidence_dir/hello.pas" <<'PASCAL'
program hello;
begin
  writeln('WASI-PROBE|ok|1000|500500');
end.
PASCAL
"$cross_compiler" -Twasip1 -O- -o"$evidence_dir/hello.wasm" "$evidence_dir/hello.pas"
if [ ! -s "$evidence_dir/hello.wasm" ]; then
    printf 'cross compiler did not create a non-empty .wasm artifact\n' >&2
    exit 1
fi

bytes="$(wc -c < "$evidence_dir/hello.wasm" | tr -d ' ')"
digest="$(sha256sum "$evidence_dir/hello.wasm" | cut -d' ' -f1)"
printf 'WASI-PROBE|ok|1000|500500\n' > "$evidence_dir/expected.stdout"
set +e
"$wasmtime_bin" run "$evidence_dir/hello.wasm" \
    > "$evidence_dir/observed.stdout" \
    2> "$evidence_dir/observed.stderr"
guest_exit=$?
set -e

if [ "$guest_exit" -ne 0 ] || ! cmp -s "$evidence_dir/expected.stdout" "$evidence_dir/observed.stdout"; then
    {
        printf 'runtime=%s\n' "$wasmtime_version_line"
        printf 'artifact_bytes=%s\n' "$bytes"
        printf 'artifact_sha256=%s\n' "$digest"
        printf 'guest_exit=%s\n' "$guest_exit"
        printf 'result=runtime-smoke-mismatch\n'
    } >> "$evidence_dir/build.env"
    printf 'WASI runtime smoke mismatch; see %s\n' "$evidence_dir/build.env" >&2
    exit 1
fi

{
    printf 'runtime=%s\n' "$wasmtime_version_line"
    printf 'artifact_bytes=%s\n' "$bytes"
    printf 'artifact_sha256=%s\n' "$digest"
    printf 'guest_exit=%s\n' "$guest_exit"
    printf 'result=runtime-smoke\n'
} >> "$evidence_dir/build.env"

printf 'result=runtime-smoke (this is not native parity)\n'
printf 'artifact=%s\n' "$evidence_dir/hello.wasm"
printf 'evidence=%s\n' "$evidence_dir/build.env"
