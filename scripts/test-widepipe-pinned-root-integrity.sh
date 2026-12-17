#!/usr/bin/env bash
# #875 — незалежний негативний свідок фізичної цілісності --корінь-sens.
# Лише QA: production guard і чинні широкі тести не змінюються.
set -Eeuo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

for tool in fpc timeout git cmp grep readelf chmod mktemp sed head wc tr; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "PINNED-ROOT-БЛОК: немає обов'язкового інструмента $tool" >&2
    exit 127
  }
done

[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || {
  echo "PINNED-ROOT-БЛОК: потрібен Linux x86-64" >&2
  exit 127
}

timeout 120s bash scripts/check-pin.sh
read -r GITLINK_MODE GITLINK_TYPE PIN _ < <(git ls-tree HEAD external/sens)
[[ "$GITLINK_MODE" == 160000 && "$GITLINK_TYPE" == commit &&
   "$PIN" =~ ^[0-9a-f]{40}$ ]] || {
  echo "PINNED-ROOT-БЛОК: external/sens не є точним gitlink" >&2
  exit 2
}
test "$(git -C external/sens rev-parse HEAD)" = "$PIN"
test -s external/sens/contracts/language-contract-12.lisp
test -s external/sens/lib/domains/d5.lisp

TMP=$(mktemp -d)
cleanup() {
  local rc=$?
  if ((rc != 0)); then
    echo "PINNED-ROOT-ПРОВАЛ exit=$rc; точні діагностики збережено до завершення цього кроку" >&2
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "$TMP/units" "$TMP/bin" "$TMP/physical" "$TMP/foreign-cwd"
FPC_BIN=\${FPC:-fpc}
FPC_VERSION=$("$FPC_BIN" -iV)
echo "PINNED-ROOT-FPC version=$FPC_VERSION target=$(uname -m)"

compile_checked() {
  local source="$1"
  local name="$2"
  local log="$TMP/$name.build"
  if ! timeout 240s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl -gh \
      -Fu"$ROOT/src" -FU"$TMP/units" -FE"$TMP/bin" "-o$name" \
      "$ROOT/$source" >"$log" 2>&1; then
    cat "$log" >&2
    return 1
  fi
  test -x "$TMP/bin/$name"
}

# Fixture generator owns canonical packed T5M bytes; it is not a Lisp oracle.
compile_checked scripts/test-irwidefront.pas test-irwidefront
compile_checked src/senswidepotikelf.lpr senswidepotikelf
timeout 60s "$TMP/bin/test-irwidefront" "$TMP/physical" \
  >"$TMP/fixtures.out" 2>"$TMP/fixtures.err"
grep -Fxq 'G6.97-WIDE-FRONT-FIXTURES-OK cases=16' "$TMP/fixtures.out"

heap_ok() {
  local log="$1"
  if grep -Fq 'unfreed memory blocks' "$log"; then
    grep -Eq '(^|[[:space:]])0 unfreed memory blocks' "$log" || {
      cat "$log" >&2
      return 1
    }
  fi
}

MODE=--скомпілювати-фізичний-потік
SOURCE="$TMP/physical/09.sens"
EXPECTED="$TMP/physical/09.expected.sens"
test -s "$SOURCE" && test -s "$EXPECTED"

run_explicit() {
  local root="$1"
  local output="$2"
  local error="$3"
  (
    cd "$TMP/foreign-cwd"
    timeout 30s "$TMP/bin/senswidepotikelf" "$MODE" \
      --корінь-sens "$root" <"$SOURCE" >"$output" 2>"$error"
  )
}

# Clean pinned root: a real ELF64 PIE, executed on Linux, byte-exact output.
run_explicit "$ROOT/external/sens" "$TMP/reference.elf" "$TMP/reference.err"
heap_ok "$TMP/reference.err"
readelf -h "$TMP/reference.elf" >"$TMP/elf.header"
grep -Eq 'Type:[[:space:]]+DYN' "$TMP/elf.header"
grep -Fq 'Advanced Micro Devices X86-64' "$TMP/elf.header"
if readelf -l "$TMP/reference.elf" | grep -Eq 'INTERP|DYNAMIC'; then
  echo "PINNED-ROOT-БЛОК: ELF містить непередбачений dynamic loader/segment" >&2
  exit 1
fi
chmod 700 "$TMP/reference.elf"
timeout 5s "$TMP/reference.elf" \
  >"$TMP/machine.out" 2>"$TMP/machine.err"
test ! -s "$TMP/machine.err"
cmp "$EXPECTED" "$TMP/machine.out"

# Isolated local clone: no network, no writes to external/sens.
timeout 45s git clone --quiet --shared --no-checkout \
  "$ROOT/external/sens" "$TMP/pinned-root"
timeout 30s git -C "$TMP/pinned-root" sparse-checkout init --no-cone
timeout 30s git -C "$TMP/pinned-root" sparse-checkout set --no-cone \
  'contracts/language-contract-12.lisp' 'lib/domains/d*.lisp'
timeout 30s git -C "$TMP/pinned-root" checkout --quiet --detach "$PIN"
test "$(git -C "$TMP/pinned-root" rev-parse HEAD)" = "$PIN"
test -s "$TMP/pinned-root/contracts/language-contract-12.lisp"
test -s "$TMP/pinned-root/lib/domains/d5.lisp"

run_explicit "$TMP/pinned-root" "$TMP/clone-clean.elf" "$TMP/clone-clean.err"
heap_ok "$TMP/clone-clean.err"
cmp "$TMP/reference.elf" "$TMP/clone-clean.elf"

OVERQUOTA="$TMP/overquota.sens"
head -c 65537 /dev/zero >"$OVERQUOTA"
test "$(wc -c <"$OVERQUOTA" | tr -d ' ')" = 65537

expect_preflight_rejection() {
  local label="$1"
  local root="$2"
  local expected_error="$3"
  local rc=0
  local output="$TMP/$label.stdout"
  local error="$TMP/$label.stderr"

  (
    cd "$TMP/foreign-cwd"
    timeout 30s "$TMP/bin/senswidepotikelf" "$MODE" \
      --корінь-sens "$root" <"$OVERQUOTA" >"$output" 2>"$error"
  ) || rc=$?

  [[ "$rc" -eq 2 ]] || {
    echo "PINNED-ROOT-ЗБІЙ $label: очікував exit=2, отримано $rc" >&2
    cat "$error" >&2 || true
    return 1
  }
  [[ ! -s "$output" ]] || {
    echo "PINNED-ROOT-ЗБІЙ $label: відмова опублікувала stdout" >&2
    return 1
  }
  grep -Fq "$expected_error" "$error" || {
    echo "PINNED-ROOT-ЗБІЙ $label: немає очікуваної причини відмови" >&2
    cat "$error" >&2
    return 1
  }
  if grep -Fq 'фізичний T5M перевищив 65536 байтів' "$error"; then
    echo "PINNED-ROOT-ЗБІЙ $label: stdin читався до pinned preflight" >&2
    cat "$error" >&2
    return 1
  fi
  heap_ok "$error"
}

# Negative 1: same canonical files, but HEAD is a different valid commit.
# An empty fixture commit preserves every pinned file while changing HEAD.
git -C "$TMP/pinned-root" -c user.name='Pinned Root Fixture' \
  -c user.email='pinned-root-fixture@invalid.example' \
  commit --allow-empty --quiet -m 'fixture: інший SHA для #875'
WRONG_HEAD=$(git -C "$TMP/pinned-root" rev-parse HEAD)
test "$WRONG_HEAD" != "$PIN"
expect_preflight_rejection wrong-head "$TMP/pinned-root" \
  'корінь SENS має інший pinned commit'
timeout 30s git -C "$TMP/pinned-root" checkout --quiet --detach "$PIN"
test "$(git -C "$TMP/pinned-root" rev-parse HEAD)" = "$PIN"

# Negative 2: alter an actual D5 projection row without changing its
# S-expression/table shape. assume-unchanged makes status falsely clean;
# the content hash must still be compared with the pinned Git tree.
D5="$TMP/pinned-root/lib/domains/d5.lisp"
sed -i 's/(ук додати)/(ук додати-перевірка)/' "$D5"
grep -Fq '(01010 (ук додати-перевірка)' "$D5"
test "$(grep -Fc '(ук додати-перевірка)' "$D5")" -eq 1
PINNED_D5=$(git -C "$TMP/pinned-root" rev-parse "$PIN:lib/domains/d5.lisp")
ACTUAL_D5=$(git -C "$TMP/pinned-root" hash-object --no-filters -- "$D5")
test "$ACTUAL_D5" != "$PINNED_D5"
git -C "$TMP/pinned-root" update-index --assume-unchanged -- lib/domains/d5.lisp
test -z "$(git -C "$TMP/pinned-root" status --porcelain -- lib/domains/d5.lisp)"
expect_preflight_rejection tampered-d5 "$TMP/pinned-root" \
  'Git tree: lib/domains/d5.lisp'

# Restore exact source bytes, clear the index flag, then require byte-exact
# recovery against the same baseline ELF. No state leaks into external/sens.
git -C "$TMP/pinned-root" update-index --no-assume-unchanged -- lib/domains/d5.lisp
timeout 30s git -C "$TMP/pinned-root" checkout --quiet "$PIN" -- lib/domains/d5.lisp
test -z "$(git -C "$TMP/pinned-root" status --porcelain -- lib/domains/d5.lisp)"
RESTORED_D5=$(git -C "$TMP/pinned-root" hash-object --no-filters -- "$D5")
test "$RESTORED_D5" = "$PINNED_D5"

run_explicit "$TMP/pinned-root" "$TMP/recovered.elf" "$TMP/recovered.err"
heap_ok "$TMP/recovered.err"
cmp "$TMP/reference.elf" "$TMP/recovered.elf"
test "$(git -C "$ROOT/external/sens" rev-parse HEAD)" = "$PIN"
test -z "$(git -C "$ROOT/external/sens" status --porcelain)"

echo "PINNED-ROOT-INTEGRITY-PASS FPC=$FPC_VERSION clean=ELF64+machine-byte-exact wrong-head=exit2/stdout-empty tampered-D5=exit2/stdout-empty assume-unchanged=status-clean preflight-before-stdin=yes restored=byte-exact external-sens=untouched semantic-oracle=NOT-RUN energy=NOT-MEASURED"
