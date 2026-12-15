#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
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

# Node не запускає .wasm як точку входу: `node file.wasm` — це спроба прочитати
# модуль як JavaScript. Потрібен завантажувач, який створює WASI і викликає start.
# Він пишеться в тимчасовий файл, а не лежить у репозиторії, щоб споживач не
# копіював ще один файл.
node_shim() {
  printf '%s\n' \
    'import { WASI } from "node:wasi";' \
    'import { readFile } from "node:fs/promises";' \
    'const wasi = new WASI({ version: "preview1", args: [process.argv[2]], env: {} });' \
    'const bytes = await readFile(process.argv[2]);' \
    'const { instance } = await WebAssembly.instantiate(bytes, wasi.getImportObject());' \
    'const code = wasi.start(instance);' \
    'if (code) { process.exitCode = code; }'
}

run() {
  case "$runtime" in
    wasmtime)
      # Wasmtime резервує 4 ГБ адресного простору на пам'ять модуля. У контейнері
      # або під лімітом це не вдається («mmap failed to reserve 0x104000000
      # bytes»), і виглядає як відмова модуля, а не як межа середовища.
      # Тому на саме цю помилку — одна повторна спроба з обмеженим статичним
      # розміром пам'яті. Повторюємо лише на ній, а не на будь-якому збої.
      local output
      if output="$(wasmtime run "$module" 2>&1)"; then
        printf '%s\n' "$output"
        return 0
      fi
      case "$output" in
        *"mmap failed to reserve"*)
          printf '%s\n' "wasi-run: резервування пам'яті не вдалося; повтор із обмеженим статичним розміром" >&2
          wasmtime run -O static-memory-maximum-size=16777216 "$module"
          return $?
          ;;
        *)
          printf '%s\n' "$output"
          return 1
          ;;
      esac
      ;;
    wasmer)   wasmer run "$module" ;;
    wasm3)    wasm3 "$module" ;;
    node)
      local shim
      shim="$(mktemp --suffix=.mjs)"
      node_shim > "$shim"
      node "$shim" "$module"
      local code=$?
      rm -f "$shim"
      return $code
      ;;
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
