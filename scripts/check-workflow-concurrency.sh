#!/usr/bin/env bash
# G6.241 — pull_request-workflow з FPC мусить скасовувати застарілі прогони.
#
# Навіщо: 30.10 CI стояв у черзі десятками хвилин, бо кожен новий push того
# самого PR ставав у чергу за попереднім замість скасування. Власник прямо
# вимагає не витрачати енергію на зайве — а паралельні прогони того самого
# PR і є зайве.
#
# Перевіряємо лише ті workflow, що (а) ставлять fp-compiler і (б) мають
# pull_request-тригер: саме вони множаться на кожен push. Нічні schedule-
# прогони НЕ скасовуємо — там скасування зламало б сенс.
set -uo pipefail
cd "$(dirname "$0")/.."

has_pull_request_trigger() {
  local file=$1 line in_on=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^on:[[:space:]]*(#.*)?$ ]]; then
      in_on=1
      continue
    fi
    (( in_on )) || continue
    [[ "$line" =~ ^[^[:space:]#] ]] && break
    [[ "$line" =~ ^\ \ pull_request:([[:space:]]*(#.*)?)?$ ]] && return 0
  done < "$file"
  return 1
}

fail=0
checked=0
for f in .github/workflows/*.yml; do
  [ -e "$f" ] || continue
  grep -q 'fp-compiler' "$f" || continue
  # тригер pull_request у блоці on: — без зовнішнього парсера.
  has_pull_request_trigger "$f" || continue
  checked=$((checked+1))
  if ! grep -q '^concurrency:' "$f"; then
    echo "WORKFLOW-CONCURRENCY-FAIL $f: pull_request-прогін без concurrency — застарілі прогони не скасовуються" >&2
    fail=1
    continue
  fi
  if ! grep -q 'cancel-in-progress' "$f"; then
    echo "WORKFLOW-CONCURRENCY-FAIL $f: є concurrency, але без cancel-in-progress" >&2
    fail=1
    continue
  fi
  echo "WORKFLOW-CONCURRENCY-OK   $f"
done

if [ "$fail" -ne 0 ]; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::error title=CI-черга::pull_request-workflow без cancel-in-progress множить чергу; додайте блок concurrency" >&2
  fi
  exit 1
fi
echo "WORKFLOW-CONCURRENCY-PASS перевірено=$checked"
