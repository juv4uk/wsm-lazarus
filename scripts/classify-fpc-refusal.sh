#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Класифікувати ВІДМОВУ компілятора на WASI-цілі: чому саме він відмовив.
#
# Навіщо окремий скрипт. Зонд цілі (`scripts/wasi-probe.sh`) довгий час мав
# один присудок на всі невдачі — `target-absent`. Це неправда в трьох різних
# випадках, і кожен вимагає іншої дії:
#
#   cross-compiler-missing  — ціль у компіляторі Є, але немає ppcrosswasm32.
#                             Лікується встановленням/збиранням крос-компілятора.
#   units-missing           — крос-компілятор є, але для цілі немає RTL-юнітів.
#                             Лікується збиранням юнітів під ціль.
#   target-absent           — компілятор не знає такої назви цілі взагалі.
#                             Лікується іншим компілятором або іншою назвою.
#   unsupported-flag        — зонд смикнув прапорець, якого не існує (`-iT`).
#                             Це помилка зонда, а не відсутність цілі.
#
# Один присудок на чотири різні причини — це перевірка, яка не може пройти
# там, де проходить, і не каже, що робити.
#
# Скрипт читає лог компілятора зі stdin або з файлу й друкує рівно одне слово.

set -euo pipefail

log="${1:-/dev/stdin}"

if [ ! -r "$log" ]; then
    echo "usage: classify-fpc-refusal.sh <compiler-log>" >&2
    exit 2
fi

# Порядок перевірок важливий: найконкретніша причина першою. «Illegal parameter»
# від -iT теж згадує target, тому перевірка прапорця стоїть раніше за загальну.
if grep -qiE 'illegal parameter|unknown option|invalid option' "$log"; then
    echo unsupported-flag
elif grep -qiE 'ppcrosswasm32|cannot find.*cross|no cross.?compiler' "$log"; then
    echo cross-compiler-missing
elif grep -qiE "can't find unit (system|rtl|sysutils)|cannot find unit (system|rtl|sysutils)" "$log"; then
    echo units-missing
elif grep -qiE 'target not supported|unsupported target|unknown target|invalid target' "$log"; then
    echo target-absent
elif grep -qiE 'error:|fatal:' "$log"; then
    # Відмова є, причина не розпізнана. Це чесніше за «цілі немає»: ми справді
    # не знаємо, і наступний читач бачить лог.
    echo unrecognised-refusal
else
    echo no-refusal
fi
