#!/usr/bin/env bash
# G6.x — текстовий REPL на Free Vision, який РЕАЛЬНО обчислює.
#
# Що саме доводиться:
#   1. Проєкт збирається справжнім FPC разом із Free Vision (TApplication,
#      TMenuBar, TStatusLine, TWindow, TListBox, TStringCollection, TInputLine).
#   2. Бінарник запускається й завершується: без термінала він відмовляє
#      названим кодом 3, а не висить і не падає в InitVideo.
#   3. Headless-свідок: «--без-вікон "(додати 2 3)"» друкує рівно «5»,
#      і в stderr названо, що в образі лежить опкод add (01 D8) за зсувом 130.
#      Отже число приходить із машинної інструкції, а не з echo-loop.
#   4. Негативний свідок: «--без-вікон "(додати 2 3 4)"» відмовляє з кодом,
#      відмінним від 0, і не друкує жодного числа в stdout.
#   5. Якщо є script(1) — той самий обчислювач перевіряється у справжньому
#      псевдотерміналі: набрана форма + Enter дають у вікні «2 3) … 5».
#   6. Кирилиця у вікні — це справжні UTF-8 байти, а не CP437-сміття
#      консольного драйвера. Заголовок вікна, підказки історії, статус-рядок
#      і «→» звіряються побайтово (grep за hex-послідовностями), а сліди
#      старого дефекту («ΓåÆ» для «→», «╨º» для «Ч») мусять бути відсутні.
set -uo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT"

TRAP_MSG='echo "SENS-REPL-TUI-ТЕСТ-ВІДМОВА рядок=$LINENO команда=$BASH_COMMAND" >&2'
trap "$TRAP_MSG" ERR

[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || {
  echo 'SENS-REPL-TUI-БЛОК: потрібен Linux x86-64' >&2; exit 127; }
for exe in fpc timeout mktemp grep sed cmp; do
  command -v "$exe" >/dev/null || {
    echo "SENS-REPL-TUI-БЛОК: відсутній $exe" >&2; exit 127; }
done

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/u" "$TMP/b"

FPC_BIN=${FPC:-fpc}
set -e

# --- 0. Збірка -------------------------------------------------------
# Free Vision живе в окремому пакунку FPC (fp-units-fv); якщо його немає,
# компілятор скаже «Fatal: Can't find unit App» — це названа відмова, а не
# привід вважати перевірку зеленою.
if ! timeout 240s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl \
     -Fu"$ROOT/src" -FU"$TMP/u" -FE"$TMP/b" \
     -osensrepltui "$ROOT/src/sensrepltui.lpr" >"$TMP/build.log" 2>&1; then
  echo 'SENS-REPL-TUI-ЗБІЙ: збірка sensrepltui.lpr' >&2
  cat "$TMP/build.log" >&2
  exit 1
fi
BIN="$TMP/b/sensrepltui"
[[ -x "$BIN" ]] || {
  echo "SENS-REPL-TUI-ЗБІЙ: немає бінарника $BIN" >&2; exit 1; }
echo 'SENS-REPL-TUI-OK збірка Free Vision + D12'

CHECKS=0
ok() { CHECKS=$((CHECKS+1)); echo "SENS-REPL-TUI-OK $1"; }
bad() { echo "SENS-REPL-TUI-ЗБІЙ $1" >&2; exit 1; }

# Навмисну відмову беремо в конструкцію «команда || код=$?»: це умова,
# тому ні set -e, ні ERR-пастка на неї не спрацьовують.

# --- 1. Бінарник запускається й завершується без термінала -----------
RC=0
timeout 20s "$BIN" </dev/null >"$TMP/tui.out" 2>"$TMP/tui.err" || RC=$?
[[ "$RC" -eq 3 ]] || bad "без термінала код $RC, а не 3"
grep -Fq 'SENS-REPL-TUI-ВІДМОВА' "$TMP/tui.err" || \
  bad 'відмова без термінала не названа'
# FPC 3.3.1 (trunk): RTL при завершенні шле ESC[?2004l (вимкнення bracketed
# paste) навіть без термінала. Дозволяємо рівно цю послідовність, нічого іншого.
if [[ "$(od -An -c "$TMP/tui.out" | tr -d ' \n')" == '033[?2004l' ]]; then : > "$TMP/tui.out"; fi
[[ ! -s "$TMP/tui.out" ]] || { echo "stdout (перші 200 байт):" >&2; head -c 200 "$TMP/tui.out" | od -c >&2; bad 'без термінала щось надруковано в stdout'; }
ok 'бінарник запускається й завершується (без термінала код 3)'

# --- 2. Справжній псевдотермінал: Enter справді обчислює -------------
# Набираємо форму, Enter, потім Alt-X. Тут звіряємо, що число справді
# обчислене: ASCII-частини рядка історії «2 3)» і « 5» стоять поруч.
# Саму кирилицю перевіряє крок 2б.
if command -v script >/dev/null; then
  PRC=0
  # FPC 3.3.1: keyboard/video при старті опитують термінал (kitty, DA1,
  # modifyOtherKeys) і відкидають уже набране. Тому форму набираємо лише
  # після того, як TUI готовий, а не одразу з запуском.
  { sleep 4; printf '(додати 2 3)'; sleep 2; printf '\r'; sleep 2; printf '\033x'; sleep 1; } |
    timeout 45s script -q -c "$BIN" /dev/null >"$TMP/pty.out" 2>"$TMP/pty.err" ||
    PRC=$?
  [[ "$PRC" -eq 0 ]] || {
    echo "SENS-REPL-TUI-ЗБІЙ: TUI у псевдотерміналі завершився кодом $PRC" >&2
    head -c 400 "$TMP/pty.err" >&2 || true
    exit 1
  }
  sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\x1b[()][AB0]//g' \
    "$TMP/pty.out" >"$TMP/pty.txt" 2>/dev/null || cp "$TMP/pty.out" "$TMP/pty.txt"
  grep -aq '2 3)' "$TMP/pty.txt" || bad 'у вікні немає набраної форми'
  grep -aq '2 3).*5' "$TMP/pty.txt" || {
    echo "pty.txt (останні 1200 байт, ESC→^):" >&2
    echo "--- навколо '2 3)' у сирому потоці (cat -v):" >&2
    grep -a -o '2 3).\{0,500\}' "$TMP/pty.out" | tail -3 | cat -v | sed 's/M-PM-[^ ]*//g' >&2
    echo "--- після стрілки (E2 86 92):" >&2
    LC_ALL=C grep -a -o $'\xe2\x86\x92.\{0,40\}' "$TMP/pty.out" | cat -v | head -8 >&2
    echo "--- рядок 3 (поле вводу) і далі:" >&2
    LC_ALL=C grep -a -o $'\x1b\[3;3H.\{0,60\}' "$TMP/pty.out" | cat -v | tail -6 >&2
    bad 'у вікні немає результату 5 поруч із формою'
  }
  ok 'TUI у псевдотерміналі: Enter обчислив, Alt-X завершив (код 0)'

  # --- 2б. Кирилиця у вікні — саме UTF-8, а не CP437-сміття -----------
  # Дефект, який тут закривається: консольний драйвер Free Vision тримає
  # буфер у CP437 і, коли LANG містить «.UTF-8», перекодовує КОЖЕН байт
  # клітинки як знак CP437. Українська літера займає два байти UTF-8,
  # тобто дві клітинки, і кожен перекодовувався окремо: «→» (E2 86 92)
  # ставало «ΓåÆ» (CE 93 C3 A5 C3 86). Тепер вікно малює власний
  # UpdateScreen за екранним набором SENS-1, тому в термінал ідуть
  # справжні UTF-8 байти. Звіряємо це побайтово, а не «на око»:
  # літери в grep задані hex-послідовностями, тож перевірка не залежить
  # ні від локалі, ні від того, як цей файл збережено.
  hexbytes() {  # $1 — hex без пробілів; printf %b дає рівно ці байти
    local h="$1" out=""
    while [ -n "$h" ]; do out="$out\\x${h:0:2}"; h="${h:2}"; done
    printf '%b' "$out"
  }
  utf8_mai() {  # $1 — hex UTF-8, $2 — людська назва
    LC_ALL=C grep -aq "$(hexbytes "$1")" "$TMP/pty.txt" || \
      bad "у вікні немає UTF-8 «$2»"
  }
  utf8_nema() {  # $1 — hex, $2 — назва сліду дефекту
    if LC_ALL=C grep -aq "$(hexbytes "$1")" "$TMP/pty.txt"; then
      bad "у вікні лишилося CP437-сміття «$2»"
    fi
  }
  # Заголовок вікна «Середовище SENS — обчислювач D12».
  utf8_mai d0a1d0b5d180d0b5d0b4d0bed0b2d0b8d189d0b5 'Середовище'
  # Підказка в історії «Введіть (додати 2 3) і натисніть Enter».
  utf8_mai d092d0b2d0b5d0b4d196d182d18c 'Введіть'
  # Статус-рядок «Enter Обчислити».
  utf8_mai d09ed0b1d187d0b8d181d0bbd0b8d182d0b8 'Обчислити'
  # Стрілка результату — саме UTF-8 (E2 86 92), не CP437.
  utf8_mai e28692 '→'
  # Слід старого дефекту: «ΓåÆ» замість «→».
  utf8_nema ce93c3a5c386 'ΓåÆ'
  # Загальніший слід: «╨º» — так виглядало «Ч» після CP437-перекодування.
  utf8_nema e295a8c2ba '╨º'
  ok 'кирилиця у вікні — UTF-8 (заголовок, історія, статус-рядок, «→»), CP437-сміття немає'
else
  echo 'SENS-REPL-TUI-ПРИМІТКА немає script(1) — TUI без pty не перевіряється' >&2
fi

# --- 3. Headless-свідок: справжнє обчислення -------------------------
# Форма → очікуваний stdout. Кожен випадок іде через той самий шлях, що
# й вікно: розбір → ELF із add → запуск → stdout.
headless() {  # $1 — текст форми, $2 — очікуваний stdout
  local zapyt="$1" wanted="$2" rc
  rc=0
  timeout 30s "$BIN" --без-вікон "$zapyt" >"$TMP/hl.out" 2>"$TMP/hl.err" || rc=$?
  [[ "$rc" -eq 0 ]] || {
    echo "SENS-REPL-TUI-ЗБІЙ: код $rc для «$zapyt»" >&2
    cat "$TMP/hl.err" >&2
    exit 1
  }
  # FPC 3.3.1: RTL при виході дописує ESC[?2004l навіть без термінала —
  # це не результат обчислення, тож прибираємо саме цю послідовність.
  LC_ALL=C sed -i $'s/\x1b\\[?2004l//g' "$TMP/hl.out"
  [[ "$(cat "$TMP/hl.out")" == "$wanted" ]] || {
    echo "SENS-REPL-TUI-ЗБІЙ: «$zapyt» дала «$(cat "$TMP/hl.out")»," \
      "а не «$wanted»" >&2
    cat "$TMP/hl.err" >&2
    exit 1
  }
  grep -Fq 'опкод-add=01d8' "$TMP/hl.err" || {
    echo "SENS-REPL-TUI-ЗБІЙ: немає свідка опкоду add для «$zapyt»" >&2
    cat "$TMP/hl.err" >&2
    exit 1
  }
  grep -Fq 'зсув-у-файлі=130' "$TMP/hl.err" || {
    echo "SENS-REPL-TUI-ЗБІЙ: зсув опкоду не 130 для «$zapyt»" >&2
    exit 1
  }
}

headless '(додати 2 3)' '5'
ok 'headless «(додати 2 3)» → 5 (вимога задачі буквально)'
headless '(додати 0 0)' '0'
headless '(додати -5 2)' '-3'
headless '(додати 2047 -2048)' '-1'
ok 'headless межі D12: 0+0, -5+2, 2047+(-2048)'

# Рівно байти «5\n», без жодного зайвого байта в stdout.
timeout 30s "$BIN" --без-вікон '(додати 2 3)' >"$TMP/piat.out" 2>/dev/null
# FPC 3.3.1 RTL дописує ESC[?2004l при виході; інших зайвих байтів бути не повинно.
LC_ALL=C sed -i $'s/\x1b\\[?2004l//g' "$TMP/piat.out"
printf '5\n' >"$TMP/piat.wanted"
cmp "$TMP/piat.wanted" "$TMP/piat.out" || bad 'stdout не рівно «5\n»'
ok 'stdout рівно «5\n» — жодного декору навколо числа'

# --- 4. Негативні свідки: відмова, а не тихе число -------------------
vidmova() {  # $1 — текст, $2 — підрядок діагностики
  local zapyt="$1" oznaka="$2" rc
  rc=0
  timeout 30s "$BIN" --без-вікон "$zapyt" >"$TMP/neg.out" 2>"$TMP/neg.err" || rc=$?
  [[ "$rc" -ne 0 ]] || {
    echo "SENS-REPL-TUI-ЗБІЙ: «$zapyt» прийнято (код 0)" >&2
    exit 1
  }
  LC_ALL=C sed -i $'s/\x1b\\[?2004l//g' "$TMP/neg.out"  # RTL FPC 3.3.1
  [[ ! -s "$TMP/neg.out" ]] || {
    echo "SENS-REPL-TUI-ЗБІЙ: «$zapyt» щось надрукувала в stdout" >&2
    exit 1
  }
  grep -Fq 'SENS-REPL-БЕЗ-ВІКОН-ВІДМОВА' "$TMP/neg.err" || {
    echo "SENS-REPL-TUI-ЗБІЙ: відмова не названа для «$zapyt»" >&2
    cat "$TMP/neg.err" >&2
    exit 1
  }
  grep -Fq "$oznaka" "$TMP/neg.err" || {
    echo "SENS-REPL-TUI-ЗБІЙ: немає «$oznaka» для «$zapyt»" >&2
    cat "$TMP/neg.err" >&2
    exit 1
  }
}

vidmova '(додати 2 3 4)' 'зайвий доданок'
ok 'негативний свідок «(додати 2 3 4)» → відмова з кодом ≠ 0'
vidmova '(додати 2)' 'рівно два доданки'
vidmova '(додати 2 3' 'не закрита'
vidmova '(додати 2 3) хвіст' 'зайвий текст'
vidmova '(add 2 3)' '«додати»'
vidmova '(додати 5000 1)' 'D12'
vidmova '(додати 2048 0)' 'D12'
ok 'негативні свідки: арність, дужки, англійська голова, межа D12'

# Хибний виклик без форми — теж названа відмова.
VRC=0
timeout 20s "$BIN" --без-вікон >"$TMP/vyk.out" 2>"$TMP/vyk.err" || VRC=$?
[[ "$VRC" -ne 0 ]] || bad 'виклик без форми прийнято'
grep -Fq 'виклик:' "$TMP/vyk.err" || bad 'підказка виклику не названа'
ok 'виклик без форми → відмова з підказкою'

# --- 5. Каркас: правильні типи Free Vision --------------------------
# Меню й статус-рядок українською; користувацькі команди від 100;
# обʼєкт застосунку — через New(PSensReplApp, Init); історія — TListBox
# над TStringCollection, не абстрактний TListViewer.
grep -Fq "'~Ф~айл'" "$ROOT/src/sensrepltui.lpr" || bad 'меню «Файл» не українське'
grep -Fq "'~С~ередовище'" "$ROOT/src/sensrepltui.lpr" || \
  bad 'меню «Середовище» не українське'
grep -Fq 'cmSensOsnova = 100' "$ROOT/src/sensrepltui.lpr" || \
  bad 'межа користувацьких команд не 100'
grep -Fq 'New(PSensReplApp, Init)' "$ROOT/src/sensrepltui.lpr" || \
  bad 'обʼєкт застосунку не створюється через New(PSensReplApp, Init)'
grep -Fq 'New(PListBox, Init(R, 1, Smuh))' "$ROOT/src/sensrepltui.lpr" || \
  bad 'історія не TListBox'
grep -Fq 'New(PStringCollection, Init(0, 10))' "$ROOT/src/sensrepltui.lpr" || \
  bad 'історія не над TStringCollection'
grep -Fq 'New(PInputLine, Init(R, VelychinaVvodu))' "$ROOT/src/sensrepltui.lpr" || \
  bad 'немає поля вводу TInputLine'
grep -Fq 'New(PListViewer' "$ROOT/src/sensrepltui.lpr" && \
  bad 'історія створює абстрактний TListViewer'
ok 'каркас: меню українською, команди від 100, TListBox+TStringCollection, New(…, Init)'

echo "SENS-REPL-TUI-ГАРАЗ перевірок=$CHECKS headless=4" \
  "негативних=8 utf8-вікно=4 опкод-add=01d8 зсув=130"
echo "SENS-REPL-TUI-МЕЖА=вікно-малює-TApplication-число-рахує-машинна-add" \
  "форма-лише-(додати-N-M)-без-середовища-сеансу"
