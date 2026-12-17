#!/usr/bin/env bash
# G6.229 + #805 — FPC-бюджет завжди показує повний інвентар квот.
# Перевіряємо PASS/FAIL, списки файлів та GitHub Step Summary у тимчасовому дереві.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

CHECKS=0
ok()   { CHECKS=$((CHECKS+1)); echo "BUDGET-ANNOT-OK   $*"; }
bad()  { echo "BUDGET-ANNOT-ЗБІЙ $*" >&2; exit 1; }
has()  { printf '%s' "$1" | grep -Fq -- "$2"; }

mkdir -p "$TMP/.github/workflows" "$TMP/scripts"
cp "$ROOT/scripts/check-workflow-fpc-budget.sh" "$TMP/scripts/"

# 1) Усі дозволені тригери та два різні типи нічного workflow.
cat > "$TMP/.github/workflows/core1-repl.yml" <<'YML'
name: core1-repl
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
jobs:
  a:
    runs-on: ubuntu-24.04
    steps:
      - run: sudo apt-get install -y fp-compiler
YML

cat > "$TMP/.github/workflows/fpc-headless.yml" <<'YML'
name: fpc-headless
on:
  pull_request:
jobs:
  a:
    steps:
      - run: sudo apt-get install -y fp-compiler
YML

cat > "$TMP/.github/workflows/wide-pipe-stdin-memory.yml" <<'YML'
name: wide-pipe
on:
  pull_request:
jobs:
  a:
    steps:
      - run: sudo apt-get install -y fp-compiler
YML

cat > "$TMP/.github/workflows/night-apt.yml" <<'YML'
name: nightly apt
on:
  schedule:
    - cron: "5 3 * * *"
jobs:
  a:
    steps:
      - run: sudo apt-get install -y fp-compiler
YML

cat > "$TMP/.github/workflows/night-cached.yml" <<'YML'
name: nightly cached
# fp-compiler is restored via the shared cache helper.
on:
  schedule:
    - cron: "15 3 * * *"
jobs:
  a:
    steps:
      - run: ./scripts/fpc-restore.sh
      - run: sudo apt-get install -y --no-install-recommends binutils
YML

cat > "$TMP/.github/workflows/night-mixed.yml" <<'YML'
name: nightly mixed jobs
on:
  schedule:
    - cron: "20 3 * * *"
jobs:
  fpc-trunk:
    steps:
      - run: ./scripts/fpc-restore.sh
  lazarus:
    steps:
      - run: |
          sudo apt-get install -y --no-install-recommends \\
            fp-compiler lcl-gtk2-3.0 lazarus-src-3.0 xvfb
YML

# 2) PASS: повний інвентар друкується навіть коли жоден ліміт не перевищений.
SUM_PASS="$TMP/summary-pass.md"
out=$(cd "$TMP" && FPC_BUDGET_NIGHTLY_APT=2 GITHUB_STEP_SUMMARY="$SUM_PASS" bash scripts/check-workflow-fpc-budget.sh 2>&1)
rc=$?
[ "$rc" -eq 0 ] && ok "чисте дерево: гейт проходить" || bad "чисте дерево впало (rc=$rc): $out"
has "$out" "FPC-BUDGET workflows=6 push=1/1 pull_request=3/3 schedule=3 schedule_apt=2/2 schedule_cached=1" && ok "точні лічильники квот" || bad "неправильні лічильники: $out"
has "$out" "FPC-BUDGET-INVENTORY" && ok "інвентар присутній у stdout при PASS" || bad "немає інвентарю при PASS"
has "$out" "core1-repl.yml" && ok "push-файл названий при PASS" || bad "немає core1-repl.yml"
has "$out" "fpc-headless.yml" && ok "перший PR-файл названий при PASS" || bad "немає fpc-headless.yml"
has "$out" "wide-pipe-stdin-memory.yml" && ok "другий PR-файл названий при PASS" || bad "немає wide-pipe-stdin-memory.yml"
has "$out" "night-apt.yml" && ok "безумовний нічний apt workflow названий" || bad "немає night-apt.yml"
has "$out" "night-cached.yml" && ok "кешований нічний workflow названий" || bad "немає night-cached.yml"
apt_inventory=$(printf '%s\n' "$out" | sed -n '/^schedule_apt /,/^schedule_cached /p')
cached_inventory=$(printf '%s\n' "$out" | sed -n '/^schedule_cached /,/^FPC-BUDGET-PASS$/p')
has "$apt_inventory" "night-mixed.yml" && ok "змішаний workflow із окремою apt job класифікований як apt" || bad "змішаний workflow прихований у cached"
has "$cached_inventory" "night-cached.yml" && ok "cached workflow із binutils apt лишився кешованим" || bad "binutils помилково класифіковано як FPC apt"
if has "$cached_inventory" "night-mixed.yml"; then
  bad "змішаний workflow помилково потрапив у cached"
else
  ok "змішаний workflow відсутній у cached"
fi
[ -s "$SUM_PASS" ] && ok "PASS записав GitHub Step Summary" || bad "PASS summary порожній"
grep -q 'Інвентар FPC-бюджету' "$SUM_PASS" && ok "PASS summary має заголовок" || bad "PASS summary без заголовка"
grep -q 'night-cached.yml' "$SUM_PASS" && ok "PASS summary містить кешований файл" || bad "PASS summary не називає кешований файл"

# 3) Перевищуємо push і нічний apt ліміти: гейт називає точні винні файли.
cat > "$TMP/.github/workflows/zai-vyi.yml" <<'YML'
name: зайвий push
on:
  push:
    branches: [main]
jobs:
  a:
    steps:
      - run: sudo apt-get install -y fp-compiler
YML

cat > "$TMP/.github/workflows/night-extra.yml" <<'YML'
name: extra nightly apt
on:
  schedule:
    - cron: "25 3 * * *"
jobs:
  a:
    steps:
      - run: sudo apt-get install -y fp-compiler
YML

out=$(cd "$TMP" && FPC_BUDGET_NIGHTLY_APT=1 bash scripts/check-workflow-fpc-budget.sh 2>&1)
rc=$?
[ "$rc" -eq 1 ] && ok "перевищення квот завершується failure" || bad "гейт не впав (rc=$rc): $out"
has "$out" "FPC-BUDGET-FAIL на push" && ok "названо клас push-збою" || bad "немає повідомлення про push"
has "$out" "zai-vyi.yml" && ok "названо зайвий push-файл" || bad "зайвий push-файл не названо"
has "$out" "FPC-BUDGET-FAIL нічних безумовних apt-встановлень" && ok "названо клас нічного збою" || bad "немає повідомлення про schedule apt"
has "$out" "night-extra.yml" && ok "названо зайвий нічний apt-файл" || bad "нічний apt-файл не названо"
has "$out" "::error title=FPC-бюджет::" && ok "є GitHub UI annotation" || bad "немає ::error annotation"
has "$out" "workflow_dispatch" && ok "є підказка виправлення" || bad "анотація без workflow_dispatch"
has "$out" "FPC-BUDGET-INVENTORY" && ok "інвентар лишається видимим при FAIL" || bad "інвентар відсутній при FAIL"

# 4) FAIL summary містить повний інвентар та винні файли.
SUM_FAIL="$TMP/summary-fail.md"
(cd "$TMP" && FPC_BUDGET_NIGHTLY_APT=1 GITHUB_STEP_SUMMARY="$SUM_FAIL" bash scripts/check-workflow-fpc-budget.sh >/dev/null 2>&1 || true)
[ -s "$SUM_FAIL" ] && ok "FAIL записав GitHub Step Summary" || bad "FAIL summary порожній"
grep -q 'Інвентар FPC-бюджету' "$SUM_FAIL" && ok "FAIL summary має загальний інвентар" || bad "FAIL summary без інвентарю"
grep -q 'zai-vyi.yml' "$SUM_FAIL" && ok "FAIL summary називає push-порушника" || bad "FAIL summary не називає push-порушника"
grep -q 'night-extra.yml' "$SUM_FAIL" && ok "FAIL summary називає нічного порушника" || bad "FAIL summary не називає нічного порушника"
grep -q 'FPC-бюджет перевищено' "$SUM_FAIL" && ok "FAIL summary має діагностичний заголовок" || bad "FAIL summary без заголовка перевищення"

echo "BUDGET-ANNOT-PASS checks=$CHECKS"
