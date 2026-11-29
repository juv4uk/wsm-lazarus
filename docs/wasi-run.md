# Спільний WASI runner

`scripts/wasi-run.sh` перевіряє один **WASI Preview 1 core module** на збіг
stdout, stderr і guest exit code. Він не перевіряє import section, WIT,
capability allowlist або семантику мови. Це окремі acceptance checks.

## Виклик

```sh
WASI_RUNTIME=wasmtime WASI_RUNTIME_VERSION=51.0.0 \
  bash scripts/wasi-run.sh module.wasm $'(A . B)\n' '' 0 ''
```

Аргументи: модуль, очікувані байти stdout як рядок, stdin-текст (необов'язково),
очікуваний guest exit (типово `0`) та очікувані байти stderr (типово порожньо).
Для довільного бінарного виводу задайте `WASI_EXPECTED_STDOUT_FILE` і, за
потреби, `WASI_EXPECTED_STDERR_FILE`. Для stdin, що не вміщується в аргумент
командного рядка, використовуйте зовнішній host adapter, а не shell-рядок.

За замовчуванням використовується лише Wasmtime **51.0.0**. `WASI_RUNTIME`
можна явно встановити в `wasmer` або `wasm3`, але тоді обов'язково передати
точний `WASI_RUNTIME_VERSION`. Автоматичного fallback немає; Node.js direct
`.wasm` запуск не є WASI host.

## Коди виходу runner-а

| Код | Значення |
| --- | --- |
| `0` | stdout, stderr і guest exit точно збігаються з очікуванням |
| `1` | виконання відбулося, але witness contract не збігся |
| `2` | runtime відсутній, не відповідає запитаній версії або не може повідомити версію |
| `3` | відома runtime/instantiation/trap помилка |
| `64` | неправильне використання або некоректні аргументи |

Runner зберігає фактичні stdout/stderr у приватному `mktemp` каталозі та
порівнює файли побайтно. Кожен одночасний запуск має власний каталог, який
видаляється через `trap`.

## Межі доказу

Успішний runner result доводить тільки виконання цього модуля з цим input і
заданим stdout/stderr/exit contract на названому runtime. Він **не** доводить,
що imports дозволені: модуль може надрукувати правильний рядок, водночас
імпортуючи заборонену capability. Потрібен окремий inventory з артефакту та
порівняння з per-artifact allowlist. SENS і CML також мають звірятись кожен зі
своїм canonical oracle.

`tests/test_wasi_run_contract.sh` підміняє runtime звичайними shell-скриптами.
Це перевіряє runner's shell contract, але не запускає справжній WASM guest і
не є real guest integration receipt.
