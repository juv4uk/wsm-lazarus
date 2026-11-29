#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Зібрати крос-компілятор FPC для wasm32-wasip1 на Linux — те саме, що робить
# fpcupdeluxe у GUI на десктопі власника, але у формі, придатній для CI.
#
# Навіщо скрипт, якщо є fpcupdeluxe. fpcupdeluxe — це GUI-інсталятор: у ньому
# треба натиснути «cross», вибрати CPU wasm32 і OS wasip1, і дочекатися. Такий
# крок неможливо повторити в CI, неможливо перевірити в ревʼю й неможливо
# відтворити через рік. Тому тут ті самі дії, але командами.
#
# Що встановлено про пастки (обидві вже коштували людям часу):
#
# 1. Назва цілі ОС змінилася з `wasi` на `wasip1`. Зі старою назвою збирання
#    падає на `The Makefile doesn't support target wasm32-wasi`. У самому
#    fpcupdeluxe це був баг #747, виправлений у квітні 2025.
# 2. Гілка 3.2.x не має генератора коду для wasm32 взагалі — потрібен trunk
#    (3.3.1). Закріплений у системі fpc 3.2.2 при цьому НЕ марний: він слугує
#    bootstrap-компілятором (PP=fpc).
#
# Використання:
#   bash scripts/build-fpc-wasip1.sh --check          # лише перевірити умови
#   bash scripts/build-fpc-wasip1.sh --build          # зібрати (20+ хвилин)
#   bash scripts/build-fpc-wasip1.sh --build --probe  # зібрати й довести ділом
#
# Результат: $FPC_WASM_PREFIX/lib/fpc/3.3.1/ppcrosswasm32
#             $FPC_WASM_PREFIX/lib/fpc/3.3.1/units/wasm32-wasip1/rtl
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prefix="${FPC_WASM_PREFIX:-$HOME/fpcwasm}"
source_dir="${FPC_SOURCE_DIR:-$HOME/fpc-source}"
git_url="${FPC_GIT_URL:-https://gitlab.com/freepascal.org/fpc/source.git}"

# Точна ревізія, а не «останній trunk»: інакше через рік ніхто не знатиме, чим
# саме збирали. Порожнє значення = свідомо взяти HEAD і записати його у звіт.
pinned_revision="${FPC_REVISION:-}"

do_check=0
do_build=0
do_probe=0
for argument in "$@"; do
    case "$argument" in
        --check) do_check=1 ;;
        --build) do_build=1 ;;
        --probe) do_probe=1 ;;
        -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) printf 'unknown argument: %s\n' "$argument" >&2; exit 2 ;;
    esac
done

[ "$do_check" -eq 1 ] || [ "$do_build" -eq 1 ] || {
    printf 'usage: %s --check | --build [--probe]\n' "$0" >&2
    exit 2
}

missing=0
require() {
    if command -v "$1" >/dev/null 2>&1; then
        printf 'ok   %-12s %s\n' "$1" "$(command -v "$1")"
    else
        printf 'MISS %-12s потрібен для збирання\n' "$1"
        missing=$((missing + 1))
    fi
}

printf '== умови ==\n'
require git
require make
require fpc

if command -v fpc >/dev/null 2>&1; then
    bootstrap_version="$(fpc -iV 2>/dev/null || echo unknown)"
    printf '     bootstrap fpc %s (слугує PP=, а не ціллю)\n' "$bootstrap_version"
    case "$bootstrap_version" in
        3.2.*|3.3.*) : ;;
        *) printf 'WARN bootstrap %s може не зібрати trunk\n' "$bootstrap_version" ;;
    esac
fi

# Закріплений у системі fpc 3.2.2 не вміє ціль і не мусить: він bootstrap.
# Тут перевіряємо САМЕ те, що потрібно, а не «чи є ціль у 3.2.2».
# План друкується ДО виходу за браком інструментів: людина, що читає лог CI,
# де нічого не встановлено, все одно мусить бачити, що саме збиралося і під
# яку ціль. Інакше «MISS make» — це вся інформація, яку вона отримає.
printf '\n== план ==\n'
printf 'джерела:  %s\n' "$source_dir"
printf 'префікс:  %s\n' "$prefix"
printf 'ціль:     wasm32-wasip1 (НЕ wasi: стару назву перейменовано)\n'
printf 'ревізія:  %s\n' "${pinned_revision:-HEAD (буде записана у звіт)}"

if [ "$missing" -ne 0 ]; then
    printf '\nне вистачає %d інструмент(ів)\n' "$missing" >&2
    exit 1
fi

if [ "$do_build" -eq 0 ]; then
    printf '\n--check: умови виконано, збирання не запускалося\n'
    exit 0
fi

printf '\n== джерела ==\n'
if [ -d "$source_dir/.git" ]; then
    git -C "$source_dir" fetch --depth 1 origin || true
else
    git clone --depth 1 "$git_url" "$source_dir"
fi
if [ -n "$pinned_revision" ]; then
    git -C "$source_dir" fetch --depth 1 origin "$pinned_revision"
    git -C "$source_dir" checkout --detach "$pinned_revision"
fi
revision="$(git -C "$source_dir" rev-parse HEAD)"
printf 'rev: %s\n' "$revision"

printf '\n== збирання (це довго) ==\n'
# OPT="-O-" — з рекомендації FPC wiki для wasm: оптимізації компілятора на
# цьому етапі заважають, а не допомагають.
make -C "$source_dir" clean all \
    OS_TARGET=wasip1 CPU_TARGET=wasm32 BINUTILSPREFIX= OPT="-O-" PP=fpc

printf '\n== встановлення ==\n'
make -C "$source_dir" crossinstall \
    OS_TARGET=wasip1 CPU_TARGET=wasm32 INSTALL_PREFIX="$prefix"

cross_compiler="$prefix/lib/fpc/3.3.1/ppcrosswasm32"
if [ ! -x "$cross_compiler" ]; then
    printf 'очікував %s, не знайшов\n' "$cross_compiler" >&2
    exit 1
fi

mkdir -p "$root/evidence/fpc-wasip1"
{
    printf 'revision=%s\n' "$revision"
    printf 'bootstrap=%s\n' "$(fpc -iV 2>/dev/null || echo unknown)"
    printf 'prefix=%s\n' "$prefix"
    printf 'cross_compiler=%s\n' "$cross_compiler"
    printf 'target_os=wasip1\n'
    printf 'target_cpu=wasm32\n'
} > "$root/evidence/fpc-wasip1/build.env"
cat "$root/evidence/fpc-wasip1/build.env"

if [ "$do_probe" -eq 0 ]; then
    printf '\nкрос-компілятор зібрано. --probe доведе це ділом.\n'
    exit 0
fi

printf '\n== доказ: зібрати й запустити ==\n'
probe_dir="$root/evidence/fpc-wasip1"
cat > "$probe_dir/hello.pas" <<'PASCAL'
program hello;
begin
  writeln('WASI-PROBE|ok|1000|500500');
end.
PASCAL

# -gw вимкнено навмисно: генерація debug-інформації для wasm історично падає на
# «can't find unit linfodwrf».
"$cross_compiler" -Twasip1 -O- -o"$probe_dir/hello.wasm" "$probe_dir/hello.pas"

if [ ! -f "$probe_dir/hello.wasm" ]; then
    printf 'компілятор не створив .wasm\n' >&2
    exit 1
fi

# Розмір і дайджест — це рівно те, чого бракує записам доказів у екосистемі.
bytes="$(wc -c < "$probe_dir/hello.wasm" | tr -d ' ')"
if command -v sha256sum >/dev/null 2>&1; then
    digest="$(sha256sum "$probe_dir/hello.wasm" | cut -d' ' -f1)"
else
    digest="$(python3 -c 'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$probe_dir/hello.wasm")"
fi
printf 'artifact_bytes=%s\nartifact_sha256=%s\n' "$bytes" "$digest" | tee -a "$probe_dir/build.env"

if command -v wasmtime >/dev/null 2>&1; then
    line="$(wasmtime run "$probe_dir/hello.wasm")"
    printf 'wasmtime=%s\n' "$line" | tee -a "$probe_dir/build.env"
    if [ "$line" = "WASI-PROBE|ok|1000|500500" ]; then
        printf 'result=parity\n' | tee -a "$probe_dir/build.env"
    else
        printf 'result=mismatch\n' | tee -a "$probe_dir/build.env"
        exit 1
    fi
else
    printf 'result=built-not-run (wasmtime відсутній)\n' | tee -a "$probe_dir/build.env"
fi
