#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Зонд цілі WASI: спершу факт, потім збирання, потім запуск.
#
# Порядок навмисний. Спершу з'ясовуємо, які цілі знає закріплений компілятор
# (`fpc -iT`), і лише якщо `wasm32-wasi` серед них — збираємо. Якщо цілі немає,
# скрипт завершується з кодом 0 і пише це в evidence: відсутність цілі в
# закріпленій версії — це теж результат, і він потрібен екосистемі, щоб не
# будувати план на припущенні.
#
# Нативне збирання й запуск виконуються завжди: вони дають еталонний рядок, з
# яким порівнюється вивід модуля. Без цього «модуль працює» означало б лише
# «модуль щось надрукував».
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${root}/evidence/wasi-target-probe"
mkdir -p "$out"

fpc_version="$(fpc -iV)"
fpc_targets="$(fpc -iT 2>/dev/null || true)"
printf '%s\n' "$fpc_targets" > "$out/fpc-targets.txt"

{
  echo "fpc_version=$fpc_version"
  echo "targets=$fpc_targets"
} | tee "$out/summary.env"

has_wasi=0
# `fpc -iT` друкує список цілей через кому; шукаємо саме wasm32-wasi.
if printf '%s' "$fpc_targets" | tr ',' '\n' | grep -qx 'wasm32-wasi'; then
  has_wasi=1
fi
echo "has_wasm32_wasi=$has_wasi" | tee -a "$out/summary.env"

# 1. Нативний еталон: той самий код, звичайний бінарник.
fpc -O2 -Mobjfpc -Sh -FE"$out" -owasi-probe-native "$root/wasi/probe.pas" >/dev/null
native_line="$(printf '1000\n' | "$out/wasi-probe-native")"
printf '%s\n' "$native_line" > "$out/native.stdout"
echo "native=$native_line"

if [ "$has_wasi" -eq 0 ]; then
  {
    echo "result=target-absent"
    echo "note=Закріплений fpc ${fpc_version} не має цілі wasm32-wasi; модуль не збирався."
    echo "native_reference=$native_line"
  } > "$out/verdict.env"
  cat "$out/verdict.env"
  exit 0
fi

# 2. Збирання під WASI.
fpc -O2 -Mobjfpc -Sh -Twasm32-wasi -FE"$out" -owasi-probe.wasm "$root/wasi/probe.pas" >/dev/null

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
