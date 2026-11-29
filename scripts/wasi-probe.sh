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

fpc_version="$(fpc -iV)"
printf '%s\n' "$fpc_version" | tee "$out/summary.env"
fpc -i > "$out/fpc-info.txt" 2>&1 || true

# 1. Нативний еталон: той самий код, звичайний бінарник.
fpc -O2 -Mobjfpc -Sh -FE"$out" -owasi-probe-native "$root/wasi/probe.pas" >/dev/null
native_line="$(printf '1000\n' | "$out/wasi-probe-native")"
printf '%s\n' "$native_line" > "$out/native.stdout"
echo "native=$native_line"

# 2. Спроба збирання під WASI — це і є перевірка цілі.
build_log="$out/wasi-build.log"
if fpc -O2 -Mobjfpc -Sh -Twasm32-wasi -FE"$out" -owasi-probe.wasm \
     "$root/wasi/probe.pas" >"$build_log" 2>&1; then
  echo "build=accepted" | tee -a "$out/summary.env"
else
  echo "build=refused" | tee -a "$out/summary.env"
  {
    echo "result=target-absent"
    echo "note=Закріплений fpc ${fpc_version} відмовив на -Twasm32-wasi; див. wasi-build.log."
    echo "native_reference=$native_line"
    echo "compiler_said=$(tail -n 3 "$build_log" | tr '\n' ' ')"
  } > "$out/verdict.env"
  cat "$out/verdict.env"
  exit 0
fi

# 3. Запуск під першим доступним середовищем виконання.
run_wasi() {
  if command -v wasmtime >/dev/null; then
    printf '1000\n' | wasmtime run "$out/wasi-probe.wasm"
  elif command -v wasmer >/dev/null; then
    printf '1000\n' | wasmer run "$out/wasi-probe.wasm"
  elif command -v node >/dev/null; then
    printf '1000\n' | node --experimental-wasi-unstable-preview1 "$out/wasi-probe.wasm"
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
