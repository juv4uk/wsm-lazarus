#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Перевіряє контракт scripts/wasi-run.sh без WASI-модуля: підмінює середовище
# виконання маленьким скриптом, який поводиться як wasmtime.
#
# Навіщо: сам скрипт не може бути перевірений у CI без справжнього .wasm, а
# контракт кодів виходу — це те, на що спиратимуться інші репозиторії. Тому
# перевіряємо саме контракт, а не наявність runtime.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
runner="$root/scripts/wasi-run.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
check() {
  local name="$1" expected_code="$2"
  shift 2
  set +e
  "$@" >"$tmp/out" 2>"$tmp/err"
  local code=$?
  set -e
  if [ "$code" -ne "$expected_code" ]; then
    echo "FAIL $name: exit $code, expected $expected_code" >&2
    sed -n '1,3p' "$tmp/err" >&2 || true
    fail=$((fail + 1))
  else
    echo "ok   $name"
  fi
}

# 1. Немає аргументів — 64.
check "usage" 64 "$runner"

# 2. Немає такого модуля — 64.
check "missing-module" 64 "$runner" "$tmp/absent.wasm" "x"

# 3. Модуль є, але немає runtime — 2.
: > "$tmp/fake.wasm"
mkdir -p "$tmp/bin"
# PATH містить лише порожній каталог: жодного wasmtime/wasmer/wasm3/node. Сам
# скрипт запускаємо через bash, бо `#!/usr/bin/env bash` теж шукає bash у PATH.
check "no-runtime" 2 env PATH="$tmp/bin" /bin/bash "$runner" "$tmp/fake.wasm" "x"

# 4. Runtime підмінено: вивід збігається — 0.
cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
echo "WASI-PROBE|ok|1000|500500"
FAKE
chmod +x "$tmp/bin/wasmtime"
check "parity" 0 env PATH="$tmp/bin:/usr/bin:/bin" "$runner" "$tmp/fake.wasm" "WASI-PROBE|ok|1000|500500"

# 5. Runtime підмінено: вивід інший — 1.
cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
echo "WASI-PROBE|ok|1000|0"
FAKE
chmod +x "$tmp/bin/wasmtime"
check "mismatch" 1 env PATH="$tmp/bin:/usr/bin:/bin" "$runner" "$tmp/fake.wasm" "WASI-PROBE|ok|1000|500500"

# 6. Runtime підмінено: падає — 3.
cat > "$tmp/bin/wasmtime" <<'FAKE'
#!/usr/bin/env bash
echo "trap" >&2
exit 134
FAKE
chmod +x "$tmp/bin/wasmtime"
check "runtime-failure" 3 env PATH="$tmp/bin:/usr/bin:/bin" "$runner" "$tmp/fake.wasm" "x"

# 7. Гілка node: `node file.wasm` не працює — потрібен завантажувач. Підмінюємо
# node скриптом, який перевіряє, що йому дали .mjs-шим, а не сам модуль.
cat > "$tmp/bin/node" <<'FAKE'
#!/usr/bin/env bash
case "$1" in
  *.mjs) ;;
  *) echo "node got a non-shim argument: $1" >&2; exit 9 ;;
esac
echo "WASI-PROBE|ok|1000|500500"
FAKE
chmod +x "$tmp/bin/node"
rm -f "$tmp/bin/wasmtime"
check "node-shim" 0 env PATH="$tmp/bin:/usr/bin:/bin" "$runner" "$tmp/fake.wasm" "WASI-PROBE|ok|1000|500500"

if [ "$fail" -ne 0 ]; then
  echo "$fail case(s) failed" >&2
  exit 1
fi
echo "wasi-run contract: all cases ok"
