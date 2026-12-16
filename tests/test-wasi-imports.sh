#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
# FPC-native WASM import parser and CLI contract tests.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FPC_BIN="${FPC:-fpc}"
for tool in "$FPC_BIN" timeout grep; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "WASI-IMPORTS-TEST-БЛОК: немає $tool" >&2
    exit 127
  }
done
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/units-cli" "$TMP/units-test"

timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl -Fu"$ROOT/scripts" \
  -FU"$TMP/units-cli" -FE"$TMP/bin" -owasi-check-imports \
  "$ROOT/scripts/wasi-check-imports.lpr" >"$TMP/cli.build" 2>&1 || {
    cat "$TMP/cli.build" >&2
    exit 1
  }
timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl -Fu"$ROOT/scripts" \
  -FU"$TMP/units-test" -FE"$TMP/bin" -otest-wasi-imports \
  "$ROOT/tests/test-wasi-imports.lpr" >"$TMP/test.build" 2>&1 || {
    cat "$TMP/test.build" >&2
    exit 1
  }

timeout 20s "$TMP/bin/test-wasi-imports" | tee "$TMP/selftest.out"
grep -Eq '^WASI-IMPORTS-TEST\|PASS\|cases=[1-9][0-9]*$' "$TMP/selftest.out"

set +e
"$TMP/bin/wasi-check-imports" "$ROOT/wasi/fixtures/witness-ok.wasm" \
  --profile "$ROOT/wasi/wasi-profile.snapshot.json" --tier witness \
  >"$TMP/allowed.out" 2>"$TMP/allowed.err"
allowed_rc=$?
"$TMP/bin/wasi-check-imports" "$ROOT/wasi/fixtures/witness-refused.wasm" \
  --profile "$ROOT/wasi/wasi-profile.snapshot.json" --tier witness \
  >"$TMP/refused.out" 2>"$TMP/refused.err"
refused_rc=$?
"$TMP/bin/wasi-check-imports" "$ROOT/wasi/fixtures/witness-ok.wasm" \
  --profile "$ROOT/wasi/wasi-profile.snapshot.json" --tier missing-tier \
  >"$TMP/tier.out" 2>"$TMP/tier.err"
tier_rc=$?
"$TMP/bin/wasi-check-imports" "$ROOT/missing.wasm" \
  --profile "$ROOT/wasi/wasi-profile.snapshot.json" --tier witness \
  >"$TMP/missing.out" 2>"$TMP/missing.err"
missing_rc=$?
set -e

test "$allowed_rc" -eq 0
grep -Fq 'WASI-IMPORTS|ok|tier=witness|imports=2' "$TMP/allowed.out"
test "$refused_rc" -eq 1
grep -Fq 'WASI-IMPORTS|refused|tier=witness' "$TMP/refused.err"
grep -Fq 'path_open' "$TMP/refused.err"
test "$tier_rc" -eq 64
test "$missing_rc" -eq 2
set +e
"$TMP/bin/wasi-check-imports" "$ROOT/wasi/fixtures/witness-ok.wasm" \
  --profile "$TMP/profile-does-not-exist.json" --tier witness \
  >"$TMP/explicit-missing-profile.out" 2>"$TMP/explicit-missing-profile.err"
explicit_missing_profile_rc=$?
test "$explicit_missing_profile_rc" -eq 2
printf '{"ratified": false, "tiers": {' >"$TMP/truncated-profile.json"
set +e
"$TMP/bin/wasi-check-imports" "$ROOT/wasi/fixtures/witness-ok.wasm" \
  --profile "$TMP/truncated-profile.json" --tier witness \
  >"$TMP/profile.out" 2>"$TMP/profile.err"
profile_rc=$?
set -e
test "$profile_rc" -eq 4
grep -Fq 'WASI-IMPORTS|profile-error|' "$TMP/profile.err"
echo 'WASI-IMPORTS-CLI|PASS exit=0,1,2,4,64'
