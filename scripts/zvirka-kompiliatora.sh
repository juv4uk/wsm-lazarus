#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
# Звірка нативного компілятора з інтерпретатором SENS: та сама програма,
# та сама відповідь. Спосіб узято з «Кісточки»: juv4uk/wsm-desktop,
# tools/pascal/kistochka/tests/codegen.sh, коміт 260de3c64 (звірка з FPC,
# приклади-відмови, заборона лишати файл після відмови).
#
# Вжиток: zvirka-kompiliatora.sh <senswidefrontelf> <sens> [тека...]
# У теці: ім'я.sens + ім'я.lisp (відповідь — ціле число) або reject_*.sens,
# який компілятор мусить відхилити. Очікувань у файлах нема: їх дає оракул.
# Коди: 0 збіг, 1 розбіжність, 2 нічим перевіряти.
set -u
export LC_ALL=C.UTF-8
[ "$#" -ge 2 ] || { echo "вжиток: $0 <компілятор> <оракул> [тека...]" >&2; exit 2; }
compiler=$1; oracle=$2; shift 2
[ "$#" -gt 0 ] || set -- wasi/samples tests/zvirka
command -v "$compiler" >/dev/null && command -v "$oracle" >/dev/null || { echo "немає компілятора чи оракула" >&2; exit 2; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

# Біти hi..lo числа з вагами 81,27,9,3,1 — один байт T5M.
trit() { local v=$1 hi=$2 lo=$3 w=81 b=0 i; for ((i=hi;i>=lo;i--)); do b=$((b+((v>>i)&1)*w)); w=$((w/3)); done; echo "$b"; }
byte() { printf "\\$(printf '%03o' "$1")"; }
# Фізичне слово D12 з цілого від -2048 до 2047: три байти.
d12() { local u=$(($1 & 4095)); byte "$(trit "$u" 11 7)"; byte "$(trit "$u" 6 2)"; byte $(($(trit "$u" 1 0) + 26)); }

passed=0 rejected=0 failed=0
fail() { echo "РОЗБІЖНІСТЬ $1: $2" >&2; failed=$((failed+1)); }
for dir in "$@"; do
  for source in "$dir"/*.sens; do
    [ -f "$source" ] || continue
    name=$(basename "$source" .sens); elf="$work/$name.elf"; rm -f "$elf"
    case $name in
      reject_*)
        if "$compiler" --скомпілювати-фізичну-форму "$source" "$elf" >/dev/null 2>&1; then
          fail "$name" "компілятор прийняв недопустиму програму"
        elif [ -e "$elf" ]; then fail "$name" "після відмови лишився файл"
        else rejected=$((rejected+1)); fi
        continue ;;
    esac
    if ! "$compiler" --скомпілювати-фізичну-форму "$source" "$elf" >"$work/$name.log" 2>&1; then
      fail "$name" "компілятор відмовив: $(head -n1 "$work/$name.log")"; continue
    fi
    oracle_out="$work/$name.oracle.out"
    if "$oracle" "${source%.sens}.lisp" >"$oracle_out" 2>"$work/$name.oracle.err"; then
      if ! said=$(tr -d '\r' <"$oracle_out"); then
        fail "$name" "не вдалося прочитати відповідь оракула"; continue
      fi
    else
      rc=$?
      oracle_error=$(head -n1 "$work/$name.oracle.err")
      detail="оракул завершився з кодом $rc"
      [ -n "$oracle_error" ] && detail="$detail: $oracle_error"
      fail "$name" "$detail"; continue
    fi
    if ! [[ $said =~ ^-?[0-9]+$ ]] || ((said < -2048 || said > 2047)); then
      fail "$name" "оракул не дав числа D12: $said"; continue
    fi
    d12 "$said" >"$work/$name.want"
    "$elf" >"$work/$name.got" 2>"$work/$name.err"; rc=$?
    if [ "$rc" -ne 0 ]; then fail "$name" "програма вийшла з кодом $rc"
    elif [ -s "$work/$name.err" ]; then fail "$name" "програма писала в stderr"
    elif ! cmp -s "$work/$name.want" "$work/$name.got"; then fail "$name" "вивід інший, оракул: $said"
    else passed=$((passed+1)); fi
  done
done
echo "ЗВІРКА-КОМПІЛЯТОРА збіг=$passed відмов=$rejected розбіжностей=$failed"
[ "$failed" -eq 0 ] || exit 1
[ "$passed" -gt 0 ] || exit 2
