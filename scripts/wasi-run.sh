#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Запустити WASI-модуль і порівняти його stdout з очікуваним рядком.
#
# Навіщо окремий скрипт: у екосистемі власника кілька репозиторіїв мають
# перевіряти WASI-модулі (CML генерує, SENS хоче виконувати свідки, wsm-os-lisp
# планує зовнішній host). Кожен із них інакше писатиме власний вибір runtime і
# власне порівняння — і «модуль працює» означатиме в кожному різне.
#
# Контракт простий і навмисно вузький:
#   wasi-run.sh <module.wasm> <expected-line> [stdin-text]
#
# Коди виходу:
#   0 — модуль виконано, stdout збігається з очікуваним рядком;
#   1 — виконано, але stdout інший (розбіжність);
#   2 — немає середовища виконання WASI;
#   3 — середовище є, але модуль не запустився.
#
# Це не замінює перевірку імпортів: модуль може мати заборонені capability і все
# одно надрукувати правильний рядок. Тут перевіряється лише вивід.
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <module.wasm> <expected-line> [stdin-text]" >&2
  exit 64
fi

module="$1"
expected="$2"
stdin_text="${3-}"

[ -f "$module" ] || { echo "no such module: $module" >&2; exit 64; }

runtime=""
if command -v wasmtime >/dev/null; then
  runtime="wasmtime"
elif command -v wasmer >/dev/null; then
  runtime="wasmer"
elif command -v wasm3 >/dev/null; then
  runtime="wasm3"
elif command -v node >/dev/null; then
  runtime="node"
fi

if [ -z "$runtime" ]; then
  echo "WASI-RUN|no-runtime|wasmtime, wasmer, wasm3 and node are all absent" >&2
  exit 2
fi

run() {
  case "$runtime" in
    wasmtime) wasmtime run "$module" ;;
    wasmer)   wasmer run "$module" ;;
    wasm3)    wasm3 "$module" ;;
    node)     node --experimental-wasi-unstable-preview1 "$module" ;;
  esac
}

if ! actual="$(printf '%s' "$stdin_text" | run 2>/tmp/wasi-run.err)"; then
  echo "WASI-RUN|failed|runtime=$runtime" >&2
  tail -n 5 /tmp/wasi-run.err >&2 || true
  exit 3
fi

if [ "$actual" = "$expected" ]; then
  echo "WASI-RUN|ok|runtime=$runtime|$actual"
  exit 0
fi

{
  echo "WASI-RUN|mismatch|runtime=$runtime"
  echo "expected=$expected"
  echo "actual=$actual"
} >&2
exit 1
