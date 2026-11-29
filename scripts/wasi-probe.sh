#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Зонд цілі WASI: спершу нативний еталон, потім спроба збирання під WASI, потім запуск.
#
# Ціль перевіряється СПРОБОЮ ЗБИРАННЯ, а не читанням списку цілей. Перша версія
# цього скрипта питала `fpc -iT`, якого не існує: компілятор відповідав "Illegal
# parameter", список був порожній, і порожній список виглядав як «цілі немає».
# Тобто зонд доповідав target-absent через власну помилку — найгірший різновид
# перевірки, бо вона не може пройти.
#
# Тепер доказом є відмова компілятора на `-Twasm32-wasi` (з його власним текстом
# у wasi-build.log) або успішне збирання й запуск.
#
# Нативне збирання й запуск виконуються завжди: вони дають еталонний рядок, з яким
# порівнюється вивід модуля. Без цього «модуль працює» означало б лише «модуль
# щось надрукував».
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${root}/evidence/wasi-target-probe"
mkdir -p "$out"

# Компілятор можна підмінити змінною: зонд має вміти перевірити і зібраний із
# джерел ppcx64, і той, що стоїть у системі. Без цього «немає цілі» завжди
# означало б «немає в тому компіляторі, що випадково перший у PATH».
FPC_BIN="${FPC_BIN:-fpc}"
if ! command -v "$FPC_BIN" >/dev/null; then
  {
    echo "result=no-compiler"
    echo "note=Компілятора $FPC_BIN немає в PATH; перевіряти ціль нема чим."
  } > "$out/verdict.env"
  cat "$out/verdict.env"
  exit 0
fi

fpc_version="$("$FPC_BIN" -iV)"
printf '%s\n' "$fpc_version" | tee "$out/summary.env"
"$FPC_BIN" -i > "$out/fpc-info.txt" 2>&1 || true

# Крос-компілятор — окреме питання від цілі.
#
# `fpc -Twasm32-wasi` виконує /usr/bin/ppcx64, звичайний x86_64-компілятор, який
# просто не знає такої цілі. Це доводить «немає в закріпленому пакеті», і НЕ
# доводить «немає в джерелах FPC»: справжній WASI-вивід робить ppcrosswasm32,
# якого в пакеті може просто не бути.
#
# Тому зонд фіксує наявність крос-компіляторів окремо. Без цього рядка
# target-absent читається як вирок мові, а не як властивість пакування.
cross_compilers=""
for candidate in ppcrosswasm32 ppcrosswasm64 ppcrossa64wasm32; do
  if command -v "$candidate" >/dev/null; then
    cross_compilers="${cross_compilers}${candidate} "
  fi
done
cross_compilers="$(printf '%s' "$cross_compilers" | sed 's/ *$//')"
echo "cross_compilers=${cross_compilers:-none}" | tee -a "$out/summary.env"

# 1. Нативний еталон: той самий код, звичайний бінарник.
"$FPC_BIN" -O2 -Mobjfpc -Sh -FE"$out" -owasi-probe-native "$root/wasi/probe.pas" >/dev/null
native_line="$(printf '1000\n' | "$out/wasi-probe-native")"
printf '%s\n' "$native_line" > "$out/native.stdout"
echo "native=$native_line"

# 2. Спроба збирання під кожну кандидатну ціль.
#
# Одна назва — це одна спроба, і невдала назва не доводить відсутності цілі. Тому
# пробуємо всі відомі імена: `wasm32-wasi` (WASI Preview 1) і `wasm32` (голий
# WebAssembly без системного інтерфейсу). Прийнята ціль і є відповіддю.
# ВАЖЛИВО ПРО НАЗВИ. У FPC `-T` задає ОПЕРАЦІЙНУ СИСТЕМУ, а не процесор, і
# правильна сучасна форма — `-Pwasm32 -Twasip1` (CPU + OS). Спроби
# `-Twasm32-wasi` і `-Twasm32` — це Rust-подібні трійки, яких FPC не знає:
# компілятор відповідає «Illegal parameter», і зонд доповідав відсутність цілі
# через власну помилку в назві.
#
# Друге: у гілці 3.2.x генератора коду для wasm32 НЕМАЄ взагалі — у дереві
# джерел є лише інертні записи cpu_wasm/system_wasm_wasm32 без каталогу
# кодогенератора. Тому 3.2.2 не збере wasm за жодної назви, і жоден пакунок
# Debian/Ubuntu не містить ppcrosswasm32. Ціль з'являється у 3.3.1/trunk.
# Зонд має це показати, а не змішувати з помилкою прапорця.
accepted=""
for spec in "wasm32-wasip1:-Pwasm32 -Twasip1" \
            "wasm32-wasip1threads:-Pwasm32 -Twasip1threads" \
            "wasm32-embedded:-Pwasm32 -Tembedded" \
            "wasm32-wasi:-Twasm32-wasi" \
            "wasm32:-Twasm32"; do
  target="${spec%%:*}"
  flags="${spec#*:}"
  log="$out/build-${target}.log"
  # shellcheck disable=SC2086
  if "$FPC_BIN" -O2 -Mobjfpc -Sh $flags -FE"$out" -o"wasi-probe-${target}.wasm" \
       "$root/wasi/probe.pas" >"$log" 2>&1; then
    echo "target_${target}=accepted" | tee -a "$out/summary.env"
    accepted="$target"
  else
    # Не всі відмови означають «цілі немає». Немає крос-компілятора — це інша
    # дія, ніж немає юнітів, і зовсім інша, ніж компілятор не знає такої назви.
    # Один присудок на всі три робить зонд непроходимим там, де він мав би
    # пройти, і не каже, що робити далі.
    reason="$(bash "$root/scripts/classify-fpc-refusal.sh" "$log")"
    echo "target_${target}=refused" | tee -a "$out/summary.env"
    echo "target_${target}_reason=${reason}" | tee -a "$out/summary.env"
    echo "  said: $(tail -n 2 "$log" | tr '\n' ' ')"
  fi
done

if [ -z "$accepted" ]; then
  {
    # Присудок береться з причин, а не з факту відмови: «немає крос-компілятора»
    # і «немає такої цілі» вимагають різних дій, і плутати їх означає знову
    # доповідати відсутність цілі через власну помилку.
    reasons="$(grep -oE 'target_[a-z0-9_-]+_reason=.*' "$out/summary.env" 2>/dev/null | cut -d= -f2 | sort -u | tr '\n' ' ')"
    case "$reasons" in
      *cross-compiler-missing*) echo "result=cross-compiler-missing" ;;
      *units-missing*)          echo "result=units-missing" ;;
      *unsupported-flag*)       echo "result=probe-flag-error" ;;
      *unrecognised-refusal*)   echo "result=unrecognised-refusal" ;;
      *)                        echo "result=target-absent" ;;
    esac
    echo "note=Закріплений fpc ${fpc_version} відмовив на всі кандидатні цілі; тексти у build-*.log."
    echo "native_reference=$native_line"
    for target in wasm32-wasip1 wasm32-wasip1threads wasm32-embedded wasm32-wasi wasm32; do
      [ -f "$out/build-${target}.log" ] || continue
      echo "compiler_said_${target}=$(tail -n 2 "$out/build-${target}.log" | tr '\n' ' ')"
    done
  } > "$out/verdict.env"
  cat "$out/verdict.env"
  exit 0
fi

echo "accepted_target=$accepted" | tee -a "$out/summary.env"
wasi_module="$out/wasi-probe-${accepted}.wasm"

# 3. Запуск під першим доступним середовищем виконання.
run_wasi() {
  if command -v wasmtime >/dev/null; then
    printf '1000\n' | wasmtime run "$wasi_module"
  elif command -v wasmer >/dev/null; then
    printf '1000\n' | wasmer run "$wasi_module"
  elif command -v node >/dev/null; then
    printf '1000\n' | node --experimental-wasi-unstable-preview1 "$wasi_module"
  else
    return 127
  fi
}

if wasi_line="$(run_wasi 2>"$out/wasi.stderr")"; then
  printf '%s\n' "$wasi_line" > "$out/wasi.stdout"
  if [ "$wasi_line" = "$native_line" ]; then
    echo "result=parity" | tee "$out/verdict.env"
  else
    {
      echo "result=mismatch"
      echo "native=$native_line"
      echo "wasi=$wasi_line"
    } | tee "$out/verdict.env"
    exit 1
  fi
else
  {
    echo "result=runtime-missing-or-failed"
    echo "note=Модуль зібрано, але середовища виконання WASI немає або воно відмовило."
  } > "$out/verdict.env"
  cat "$out/wasi.stderr" >> "$out/verdict.env" 2>/dev/null || true
  cat "$out/verdict.env"
fi
