#!/usr/bin/env bash
# G6.157 (задача #805) — бюджет workflow, що ставлять fp-compiler на push/pull_request.
#
# Вимога власника: FPC-встановлення не має розповзатися назад на кожен push
# і кожен PR. Після скорочення лишається рівно:
#   push          — 1 workflow (core1-repl.yml), це збірка+REPL на main;
#   pull_request  — 2 workflow (fpc-headless.yml — збірка, core1-repl.yml — семантика через REPL).
# Решта FPC-workflow живуть на нічному schedule або workflow_dispatch.
#
# Гейт закритий за замовчуванням: будь-який новий (або повернутий) тригер
# push/pull_request у файлі, що встановлює fp-compiler, валить перевірку.
# Нових workflow цей скрипт не створює і нічого не вимикає — лише рахує.
set -euo pipefail

cd "$(dirname "$0")/.."

PUSH_BUDGET="${FPC_BUDGET_PUSH:-1}"
PR_BUDGET="${FPC_BUDGET_PR:-3}"
# Бюджет нічного пакета: скільки workflow ще ставлять fp-compiler через apt
# безумовно (без спільного кеша). Задача #805: 248 -> 178.
NIGHTLY_BUDGET="${FPC_BUDGET_NIGHTLY_APT:-178}"
# Дозволений мінімум: єдине джерело істини для гейта.
ALLOW_PUSH="core1-repl.yml"
ALLOW_PR="core1-repl.yml fpc-headless.yml wide-pipe-stdin-memory.yml"
# wide-pipe-stdin-memory.yml доданий у бюджет PR (G6.200): тригер фільтрується
# шляхами (src/senswidepotikelf.lpr, scripts/test-widepotikelf.sh, external/sens)
# і запускає лише вже наявні native-тести. Бюджет розширено з 2 до 3 свідомо:
# альтернатива — зняти pull_request і тим вимкнути перевірку, а це заборонено.

push_count=0
pr_count=0
push_files=""
pr_files=""
push_all_files=""
pr_all_files=""
sched_count=0
sched_apt=0
sched_cached=0
sched_apt_files=""
sched_cached_files=""

# Ключі другого рівня всередині блоку on: (до першого рядка без відступу).
# Bash читає лише просту форму, яку бюджетний gate визнає авторитетною.
triggers() {
  local file="$1" line inon=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^on:[[:space:]]*(#.*)?$ ]]; then
      inon=1
      continue
    fi
    if (( inon )) && [[ "$line" =~ ^[^[:space:]#] ]]; then
      inon=0
    fi
    if (( inon )) && [[ "$line" =~ ^\ \ ([A-Za-z_][A-Za-z_0-9]*): ]]; then
      printf '%s\n' "${BASH_REMATCH[1]}"
    fi
    if [[ "$line" =~ ^on:[[:space:]]*[^[:space:]#] ]]; then
      printf 'INLINE\n'
    fi
  done < "$file"
}

# A cache helper in one job does not cover a separate job that still installs FPC.
# Join shell backslash continuations so multiline apt commands are detected too.
has_apt_fpc_install() {
  awk '
    {
      line = $0
      sub(/[[:space:]]+#.*/, "", line)
      if (pending != "") pending = pending " " line
      else pending = line

      if (pending ~ /\\[[:space:]]*$/) {
        sub(/\\[[:space:]]*$/, "", pending)
        next
      }

      if (pending ~ /apt-get[[:space:]]+install/ &&
          pending ~ /(^|[[:space:]])fp-compiler([[:space:]]|$)/) {
        found = 1
      }
      pending = ""
    }
    END {
      if (pending != "" &&
          pending ~ /apt-get[[:space:]]+install/ &&
          pending ~ /(^|[[:space:]])fp-compiler([[:space:]]|$)/) found = 1
      exit found ? 0 : 1
    }
  ' "$1"
}

for f in .github/workflows/*.yml .github/workflows/*.yaml; do
  [ -e "$f" ] || continue
  # Рахуємо лише ті workflow, що справді встановлюють fp-compiler.
  grep -q 'fp-compiler' "$f" || continue
  t=$(triggers "$f" || true)
  base=$(basename "$f")
  case $'\n'"$t"$'\n' in
    *$'\npush\n'*)
      push_count=$((push_count + 1))
      push_all_files="$push_all_files $f"
      case " $ALLOW_PUSH " in *" $base "*) ;; *) push_files="$push_files $f" ;; esac
      ;;
  esac
  case $'\n'"$t"$'\n' in
    *$'\npull_request\n'*)
      pr_count=$((pr_count + 1))
      pr_all_files="$pr_all_files $f"
      case " $ALLOW_PR " in *" $base "*) ;; *) pr_files="$pr_files $f" ;; esac
      ;;
  esac
  case $'\n'"$t"$'\n' in
    *$'\nschedule\n'*)
      sched_count=$((sched_count + 1))
      # Кеш покриває весь workflow лише якщо helper є і жодна job
      # окремо не встановлює fp-compiler через apt (наприклад, Lazarus/LCL job).
      if grep -q 'scripts/fpc-restore.sh' "$f" && ! has_apt_fpc_install "$f"; then
        sched_cached=$((sched_cached + 1))
        sched_cached_files="$sched_cached_files $f"
      else
        sched_apt=$((sched_apt + 1))
        sched_apt_files="$sched_apt_files $f"
      fi
      ;;
  esac
done

total=$(find .github/workflows -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \) | wc -l | tr -d ' ')

echo "FPC-BUDGET workflows=$total push=$push_count/$PUSH_BUDGET pull_request=$pr_count/$PR_BUDGET schedule=$sched_count schedule_apt=$sched_apt/$NIGHTLY_BUDGET schedule_cached=$sched_cached"

# Повний інвентар виводиться і при PASS, і при FAIL. Списки відрізняють
# дозволені workflow від порушників, а Step Summary зберігає той самий зріз.
print_inventory_section() {
  local title="$1"
  local files="$2"
  printf '%s:\n' "$title"
  if [ -n "$files" ]; then
    for f in $files; do
      printf '  - `%s`\n' "$f"
    done
  else
    printf '  - немає\n'
  fi
}

render_inventory() {
  echo "FPC-BUDGET-INVENTORY workflows=$total"
  print_inventory_section "push ($push_count/$PUSH_BUDGET)" "$push_all_files"
  print_inventory_section "pull_request ($pr_count/$PR_BUDGET)" "$pr_all_files"
  print_inventory_section "schedule_apt ($sched_apt/$NIGHTLY_BUDGET)" "$sched_apt_files"
  print_inventory_section "schedule_cached ($sched_cached)" "$sched_cached_files"
}

render_inventory
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo '## Інвентар FPC-бюджету'
    echo
    render_inventory
  } >> "$GITHUB_STEP_SUMMARY"
fi

fail=0

# Цей gate навмисно не запускає окремий YAML-інтерпретатор.
# Він рахує лише бюджет і форму тригерів; остаточний YAML parse виконує
# сам GitHub Actions під час прийняття workflow.
echo 'FPC-BUDGET-NOTE YAML-сумісність не моделюється бюджетним gate' >&2

if [ -n "$push_files" ] || [ "$push_count" -gt "$PUSH_BUDGET" ]; then
  echo "FPC-BUDGET-FAIL на push понад бюджет ($push_count > $PUSH_BUDGET):" >&2
  for f in $push_files; do echo "  $f" >&2; done
  fail=1
fi
if [ -n "$pr_files" ] || [ "$pr_count" -gt "$PR_BUDGET" ]; then
  echo "FPC-BUDGET-FAIL на pull_request понад бюджет ($pr_count > $PR_BUDGET):" >&2
  for f in $pr_files; do echo "  $f" >&2; done
  fail=1
fi
if [ "$sched_apt" -gt "$NIGHTLY_BUDGET" ]; then
  echo "FPC-BUDGET-FAIL нічних безумовних apt-встановлень більше бюджету ($sched_apt > $NIGHTLY_BUDGET):" >&2
  for f in $sched_apt_files; do echo "  $f" >&2; done
  fail=1
fi
if [ "$fail" -ne 0 ]; then
  # Анотація для UI й API: без неї у GitHub видно лише 'failure' без причини,
  # і кожен автор PR змушений вивантажувати логи, щоб дізнатися одне слово.
  OFFENDERS=$(printf '%s %s %s' "$push_files" "$pr_files" "$sched_apt_files" | tr -s ' ' | sed 's/^ *//;s/ *$//')
  echo "::error title=FPC-бюджет::перевищено бюджет FPC-workflow (push=$push_count/$PUSH_BUDGET pull_request=$pr_count/$PR_BUDGET schedule_apt=$sched_apt/$NIGHTLY_BUDGET); файли: ${OFFENDERS:-—}; переведіть новий workflow на workflow_dispatch" >&2
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo '## FPC-бюджет перевищено'
      echo
      echo "push=$push_count/$PUSH_BUDGET · pull_request=$pr_count/$PR_BUDGET · schedule_apt=$sched_apt/$NIGHTLY_BUDGET"
      echo
      echo "**Файли:** ${OFFENDERS:-—}"
      echo
      echo 'Виправлення: змінити блок `on:` на `workflow_dispatch` (файли не видаляти).'
    } >> "$GITHUB_STEP_SUMMARY"
  fi
  cat >&2 <<'TXT'
FPC-BUDGET-HINT: переведіть новий FPC-workflow на workflow_dispatch або
  нічний schedule (блок on:), або обґрунтуйте зміну бюджету в задачі #805.
  Файли не видаляйте: змінюється лише блок on:.
TXT
  exit 1
fi
echo "FPC-BUDGET-PASS"
