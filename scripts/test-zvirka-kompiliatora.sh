#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
# Доводить, що zvirka-kompiliatora.sh ловить розбіжності. Підставні компілятор
# і оракул відділяють перевірку самої звірки від можливостей мови. Спосіб узято
# з «Кісточки»: juv4uk/wsm-desktop, tools/pascal/kistochka/tests/
# codegen_differential_selftest.sh, коміт 260de3c64.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir "$work/t"; : >"$work/t/a.sens"; : >"$work/t/a.lisp"; : >"$work/t/reject_b.sens"
cat >"$work/oracle" <<'ORACLE'
#!/bin/sh
if [ "${MODE:-}" = oracle_nonzero ]; then
  printf '5\n'
  exit 23
fi
echo 5
ORACLE
# Відповідь 5 у D12 — байти 0, 1, 53 (вісімкою \000\001\065).
cat >"$work/compiler" <<'FAKE'
#!/bin/sh
src=$2 out=$3
case $src in *reject_*) [ "${MODE:-}" = accepts ] || { [ "${MODE:-}" != leaves ] || : >"$out"; exit 1; } ;; esac
body="printf '\000\001\065'"
[ "${MODE:-}" = output ] && body="printf '\000\001\064'"
[ "${MODE:-}" = code ] && body="$body; exit 3"
[ "${MODE:-}" = stderr ] && body="$body; echo x >&2"
printf '#!/bin/sh\n%s\n' "$body" >"$out"; chmod +x "$out"
FAKE
chmod +x "$work/oracle" "$work/compiler"
run() { rc=0; MODE=$1 bash scripts/zvirka-kompiliatora.sh "$work/compiler" "$work/oracle" "$work/t" >"$work/log" 2>&1 || rc=$?
  [ "$rc" -eq "$2" ] || { cat "$work/log"; echo "ПРОВАЛ режим=$1 код=$rc чекали=$2" >&2; exit 1; }; }
run ok 0
run output 1
run code 1
run stderr 1
run oracle_nonzero 1
grep -q 'оракул завершився з кодом 23' "$work/log" || { cat "$work/log"; echo "ПРОВАЛ: не збережено код завершення оракула" >&2; exit 1; }
run accepts 1
run leaves 1
printf '#!/bin/sh\necho так\n' >"$work/oracle"; run ok 1
echo 'ЗВІРКА-САМОПЕРЕВІРКА-ГАРАЗД режимів=8'
