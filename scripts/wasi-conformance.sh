#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Одна точка входу: перевірити WASI-модуль проти спільного профілю імпортів.
#
# Навіщо: доти інший репозиторій мусив копіювати файли навмання й сам вирішувати,
# які коди виходу що означають. Тепер він копіює два файли, які несуть контракт
# (`wasi-check-imports.lpr` і `wasi-profile.snapshot.json`), і кличе цю точку
# входу. Уся логіка присудку — тут, щоб «відповідає» означало одне й те саме в
# кожному репозиторії.
#
# Вжиток:
#   wasi-conformance.sh <module.wasm> --tier witness|collector \
#                       [--expected 'рядок'] [--stdin 'текст'] \
#                       [--profile <шлях>] [--checker <шлях>] [--no-run]
#
# Що робить, у цьому порядку:
#   1. знаходить профіль (поруч із собою, далі `../wasi/`) і друкує його стан —
#      зокрема `ratified`. Профіль, який каже `ratified: false`, — це пропозиція,
#      а не контракт, і це видно в кожному рядку виводу;
#   2. перевіряє, що `ratified` узгоджене зі `status` і з записаним комітом
#      джерела. Неузгоджене твердження не переказується як істина: у виводі буде
#      `ratified=unverified`, `honest=no`;
#   3. кличе перевіряч імпортів (`wasi-check-imports.lpr`) на модулі;
#   4. якщо є рушій WASI і передано `--expected`, виконує модуль і порівнює stdout
#      з очікуваним рядком;
#   5. друкує один машинозчитуваний підсумковий рядок `WASI-CONFORMANCE|...`.
#
# Коди виходу:
#   0 — модуль відповідає рівню (і, якщо виконувався, дав очікуваний рядок);
#   1 — модуль відхилено перевіркою імпортів;
#   2 — файл не читається або не є wasm-модулем;
#   3 — модуль відповідає профілю, але виконання не вдалося (розбіжність або збій);
#   4 — профілю немає або він нечитабельний;
#  64 — погане використання або помилка налаштування (немає FPC/перевіряча,
#       невідомий рівень, перевіряч упав).
#
# Залежності: bash, FPC + fp-units-fcl, grep, head, mktemp, dirname, rm.
# Рушій WASI не обов'язковий: без нього крок виконання позначається `skipped`,
# і це видно в підсумковому рядку, а не мовчки пропускається.
#
# Межа: тут перевіряється **оголошення** імпортів і, за наявності рушія, рядок
# виводу. Згода з оракулом, поведінка під навантаженням і те, що господар дасть
# модулеві саме ті права, які профіль дозволяє, — не доводяться (див.
# docs/wasi-adopt-in-another-repo.md).
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat >&2 <<'USAGE'
usage: wasi-conformance.sh <module.wasm> --tier <witness|collector> [options]

  --tier <name>        рівень профілю (обов'язково)
  --expected <line>    очікуваний stdout модуля; без нього виконання не порівнюється
  --stdin <text>       текст, поданий модулеві на stdin
  --profile <path>     профіль (типово: поруч із цим скриптом, далі ../wasi/)
  --checker <path>     перевіряч імпортів (типово: поруч із цим скриптом)
  --no-run             не виконувати модуль навіть за наявності рушія
  -h, --help           ця довідка
USAGE
}

die_usage() {
  printf 'wasi-conformance: %s\n' "$*" >&2
  usage
  exit 64
}

# Один машинозчитуваний рядок. Поля розділені '|', тому значення з '|'
# знешкоджуються заздалегідь.
summary() {
  local verdict="$1"
  shift
  local line="WASI-CONFORMANCE|$verdict"
  local field
  for field in "$@"; do
    line="$line|$field"
  done
  printf '%s\n' "$line"
}

# Вирізати значення поля JSON за іменем, без jq: профіль плаский, і саме тому
# тут достатньо grep. Якщо поле повторюється, береться перше.
json_field() {
  local file="$1" key="$2" raw value
  raw="$(grep -oE "\"$key\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" "$file" 2>/dev/null | head -n1)"
  [ -n "$raw" ] || return 1
  value="${raw##*:}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value#\"}"
  value="${value%\"}"
  printf '%s' "$value"
}

# Те саме для булевого поля.
json_bool() {
  local file="$1" key="$2" raw value
  raw="$(grep -oE "\"$key\"[[:space:]]*:[[:space:]]*(true|false)" "$file" 2>/dev/null | head -n1)"
  [ -n "$raw" ] || return 1
  value="${raw##*:}"
  value="${value//[[:space:]]/}"
  printf '%s' "$value"
}

detect_runtime() {
  if command -v wasmtime >/dev/null 2>&1; then printf 'wasmtime'; return 0; fi
  if command -v wasmer >/dev/null 2>&1; then printf 'wasmer'; return 0; fi
  if command -v wasm3 >/dev/null 2>&1; then printf 'wasm3'; return 0; fi
  if command -v node >/dev/null 2>&1; then printf 'node'; return 0; fi
  return 1
}

# Node не запускає .wasm як точку входу — потрібен мінімальний завантажувач.
# Він пишеться в тимчасовий файл, а не лежить у репозиторії: інакше споживач
# мусив би копіювати ще один файл.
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

module=""
tier=""
expected=""
stdin_text=""
profile_path=""
checker_path=""
do_run=1

while [ "$#" -gt 0 ]; do
  case "$1" in
    --tier)
      [ "$#" -ge 2 ] || die_usage "--tier без значення"
      tier="$2"; shift 2 ;;
    --tier=*)
      tier="${1#*=}"; shift ;;
    --expected)
      [ "$#" -ge 2 ] || die_usage "--expected без значення"
      expected="$2"; shift 2 ;;
    --expected=*)
      expected="${1#*=}"; shift ;;
    --stdin)
      [ "$#" -ge 2 ] || die_usage "--stdin без значення"
      stdin_text="$2"; shift 2 ;;
    --stdin=*)
      stdin_text="${1#*=}"; shift ;;
    --profile)
      [ "$#" -ge 2 ] || die_usage "--profile без значення"
      profile_path="$2"; shift 2 ;;
    --profile=*)
      profile_path="${1#*=}"; shift ;;
    --checker)
      [ "$#" -ge 2 ] || die_usage "--checker без значення"
      checker_path="$2"; shift 2 ;;
    --checker=*)
      checker_path="${1#*=}"; shift ;;
    --no-run)
      do_run=0; shift ;;
    -h|--help)
      usage; exit 0 ;;
    -)
      die_usage "«-» як модуль не підтримується: потрібен шлях до файлу" ;;
    -*)
      die_usage "невідомий ключ: $1" ;;
    *)
      [ -z "$module" ] || die_usage "зайвий аргумент: $1"
      module="$1"; shift ;;
  esac
done

[ -n "$module" ] || die_usage "немає шляху до модуля"
[ -n "$tier" ] || die_usage "немає --tier (witness або collector)"
case "$tier" in
  *[!A-Za-z0-9_-]*) die_usage "неприпустимий рівень: $tier" ;;
esac

# --- профіль ---------------------------------------------------------------
# Порядок пошуку: спершу поруч із точкою входу (так виглядає скопійований
# набір), потім у ../wasi/ (так виглядає цей репозиторій). Споживач, який
# поклав свій знімок поруч, ніколи не прочитає чужий.
if [ -z "$profile_path" ]; then
  if [ -f "$here/wasi-profile.snapshot.json" ]; then
    profile_path="$here/wasi-profile.snapshot.json"
  elif [ -f "$here/../wasi/wasi-profile.snapshot.json" ]; then
    profile_path="$(cd "$here/../wasi" && pwd)/wasi-profile.snapshot.json"
  fi
fi

if [ -z "$profile_path" ] || [ ! -f "$profile_path" ] || [ ! -r "$profile_path" ]; then
  summary profile-missing "reason=absent" "tier=$tier" "profile=${profile_path:-none}" "exit=4"
  printf 'wasi-conformance: профілю немає (%s). Скопіюйте wasi-profile.snapshot.json поруч із точкою входу.\n' \
    "${profile_path:-не знайдено}" >&2
  exit 4
fi

ratified_raw="$(json_bool "$profile_path" ratified || true)"
status_raw="$(json_field "$profile_path" status || true)"
version_raw="$(json_field "$profile_path" version || true)"
commit_raw="$(json_field "$profile_path" commit || true)"

if [ -z "$ratified_raw" ] || ! grep -qE '"tiers"[[:space:]]*:' "$profile_path" 2>/dev/null; then
  summary profile-missing "reason=not-a-profile" "tier=$tier" "profile=$profile_path" "exit=4"
  printf 'wasi-conformance: %s не схожий на профіль (немає полів ratified/tiers)\n' "$profile_path" >&2
  exit 4
fi

# Профіль, обірваний посеред JSON, далі дав би traceback у перевірячі, і його
# було б легко сплутати з відмовою. Ловимо тут.
profile_body="$(<"$profile_path")"
profile_tail="${profile_body##*[![:space:]]}"
profile_body="${profile_body%"$profile_tail"}"
if [ "${profile_body: -1}" != "}" ]; then
  summary profile-missing "reason=unparseable" "tier=$tier" "profile=$profile_path" "exit=4"
  printf 'wasi-conformance: %s не завершується «}»; це не цілий JSON\n' "$profile_path" >&2
  exit 4
fi

# --- чесність ratified -----------------------------------------------------
# Правило просте: твердження `ratified: true` приймається лише тоді, коли його
# підпирають `status` (не «пропозиція») і записаний коміт джерела. У будь-якому
# іншому разі у виводі буде `ratified=unverified`, а не `true`: краще сказати
# «не знаю», ніж видати пропозицію за контракт.
ratified="unverified"
honest="yes"
inconsistency=""

proposal_word=0
if printf '%s' "$status_raw" | grep -qiE 'proposal|draft|awaiting|pending|provisional|unratified'; then
  proposal_word=1
fi

case "$ratified_raw" in
  true)
    if [ -z "$status_raw" ]; then
      honest="no"; inconsistency="ratified-true-without-status"
    elif [ "$proposal_word" -eq 1 ]; then
      honest="no"; inconsistency="ratified-true-while-status-is-proposal"
    elif [ -z "$commit_raw" ]; then
      honest="no"; inconsistency="ratified-true-without-source-commit"
    else
      ratified="true"
    fi ;;
  false)
    if [ -n "$status_raw" ] && [ "$proposal_word" -eq 0 ] \
       && printf '%s' "$status_raw" | grep -qiE 'ratified|approved|adopted'; then
      honest="no"; inconsistency="ratified-false-while-status-says-ratified"
    else
      ratified="false"
    fi ;;
  *)
    honest="no"; inconsistency="ratified-not-a-boolean" ;;
esac

printf 'WASI-PROFILE|version=%s|status=%s|ratified=%s|honest=%s|commit=%s|path=%s\n' \
  "${version_raw:-unknown}" "${status_raw:-unknown}" "$ratified" "$honest" \
  "${commit_raw:-unknown}" "$profile_path"

if [ "$ratified" != "true" ]; then
  printf 'wasi-conformance: профіль %s — status=%s, ratified=%s. Це не ратифікований контракт; перевірка нижче означає лише «відповідає цьому знімку».\n' \
    "${version_raw:-?}" "${status_raw:-unknown}" "$ratified" >&2
fi
if [ "$honest" = "no" ]; then
  printf 'wasi-conformance: увага — знімок профілю суперечить сам собі (%s); ratified не переказується як true\n' \
    "$inconsistency" >&2
fi

if ! grep -qE "\"$tier\"[[:space:]]*:[[:space:]]*\{" "$profile_path" 2>/dev/null; then
  summary setup-error "reason=unknown-tier" "tier=$tier" "profile=$profile_path" "exit=64"
  printf 'wasi-conformance: у профілі немає рівня «%s»\n' "$tier" >&2
  exit 64
fi

# --- перевіряч -------------------------------------------------------------
[ -n "$checker_path" ] || checker_path="$here/wasi-check-imports.lpr"
if [ ! -f "$checker_path" ]; then
  summary setup-error "reason=checker-missing" "tier=$tier" "checker=$checker_path" "exit=64"
  printf 'wasi-conformance: немає вихідного коду перевіряча %s (скопіюйте wasi-check-imports.lpr)\n' "$checker_path" >&2
  exit 64
fi
checker_dir="$(cd "$(dirname "$checker_path")" && pwd)"
checker_unit="$checker_dir/wasiimports.pas"
if [ ! -f "$checker_unit" ]; then
  summary setup-error "reason=checker-unit-missing" "tier=$tier" "unit=$checker_unit" "exit=64"
  printf 'wasi-conformance: немає FPC-модуля %s\n' "$checker_unit" >&2
  exit 64
fi

# --- модуль ----------------------------------------------------------------
if [ ! -e "$module" ]; then
  summary unreadable "reason=missing" "tier=$tier" "module=$module" "exit=2"
  printf 'wasi-conformance: немає такого модуля: %s\n' "$module" >&2
  exit 2
fi
if [ ! -f "$module" ] || [ ! -r "$module" ]; then
  summary unreadable "reason=not-a-readable-file" "tier=$tier" "module=$module" "exit=2"
  printf 'wasi-conformance: %s не є читабельним файлом\n' "$module" >&2
  exit 2
fi

tmp="$(mktemp -d 2>/dev/null)" || {
  summary setup-error "reason=no-temp-dir" "tier=$tier" "exit=64"
  exit 64
}
# shellcheck disable=SC2064
trap "rm -rf '$tmp'" EXIT

common_fields=(
  "tier=$tier"
  "profile=${version_raw:-unknown}"
  "ratified=$ratified"
  "honest=$honest"
)

FPC_BIN="${FPC:-fpc}"
if ! command -v "$FPC_BIN" >/dev/null 2>&1; then
  summary setup-error "reason=no-fpc" "tier=$tier" "exit=64"
  printf 'wasi-conformance: немає Free Pascal compiler: %s\n' "$FPC_BIN" >&2
  exit 64
fi
mkdir -p "$tmp/units"
if ! timeout 120s "$FPC_BIN" -B -Mobjfpc -Cr -Co -Ci -gl \
  -Fu"$checker_dir" -FU"$tmp/units" -FE"$tmp" -owasi-check-imports \
  "$checker_path" >"$tmp/checker.build" 2>&1; then
  tail -n 25 "$tmp/checker.build" >&2
  summary setup-error "reason=checker-build-failed" "tier=$tier" "exit=64"
  exit 64
fi
"$tmp/wasi-check-imports" --profile "$profile_path" --tier "$tier" "$module" \
  >"$tmp/imports.out" 2>"$tmp/imports.err"
imports_code=$?

imports_count="unknown"
if [ "$imports_code" -eq 0 ]; then
  imports_count="$(grep -oE 'imports=[0-9]+' "$tmp/imports.out" | head -n1)"
  imports_count="${imports_count#imports=}"
  [ -n "$imports_count" ] || imports_count="unknown"
  printf '%s\n' "$(<"$tmp/imports.out")"
elif [ "$imports_code" -eq 1 ]; then
  printf '%s\n' "$(<"$tmp/imports.err")" >&2
  first="$(grep -E '^[[:space:]]+[^[:space:]]' "$tmp/imports.err" | head -n1)"
  first="${first#"${first%%[![:space:]]*}"}"
  first="${first//|//}"
  first="${first:0:160}"
  summary refused "${common_fields[@]}" "run=skipped" "problems=1" "first=${first:-unknown}" "exit=1"
  exit 1
elif [ "$imports_code" -eq 4 ]; then
  printf '%s\n' "$(<"$tmp/imports.err")" >&2
  summary profile-missing "reason=unparseable" "tier=$tier" "profile=$profile_path" "exit=4"
  exit 4
elif [ "$imports_code" -eq 2 ]; then
  reason="$(grep -oE 'WASI-IMPORTS\|[a-z-]+' "$tmp/imports.err" | head -n1)"
  reason="${reason#WASI-IMPORTS|}"
  printf '%s\n' "$(<"$tmp/imports.err")" >&2
  summary unreadable "reason=${reason:-not-a-module}" "tier=$tier" "module=$module" "exit=2"
  exit 2
else
  printf '%s\n' "$(<"$tmp/imports.err")" >&2
  summary setup-error "reason=checker-crashed" "checker-exit=$imports_code" "tier=$tier" "exit=64"
  exit 64
fi

# --- виконання -------------------------------------------------------------
run_state="skipped"
run_reason="disabled"
runtime=""

if [ "$do_run" -eq 1 ]; then
  runtime="$(detect_runtime || true)"
  if [ -z "$runtime" ]; then
    run_reason="no-runtime"
  elif [ -z "$expected" ]; then
    run_reason="no-expected-line"
  else
    run_failed=0
    actual=""
    case "$runtime" in
      wasmtime) run_cmd=(wasmtime run "$module") ;;
      wasmer)   run_cmd=(wasmer run "$module") ;;
      wasm3)    run_cmd=(wasm3 "$module") ;;
      node)
        node_shim >"$tmp/shim.mjs" || run_failed=1
        run_cmd=(node --experimental-wasi-unstable-preview1 "$tmp/shim.mjs" "$module")
        ;;
      *) run_failed=1 ;;
    esac

    if [ "$run_failed" -eq 0 ]; then
      if [ -n "$stdin_text" ]; then
        printf '%s' "$stdin_text" | "${run_cmd[@]}" >"$tmp/run.out" 2>"$tmp/run.err"
      else
        "${run_cmd[@]}" </dev/null >"$tmp/run.out" 2>"$tmp/run.err"
      fi
      run_code=$?
      actual="$(<"$tmp/run.out")"
      if [ "$run_code" -ne 0 ]; then
        run_state="failed"
        run_reason="runtime-exit-$run_code"
      elif [ "$actual" = "$expected" ]; then
        run_state="ok"
        run_reason="matched"
      else
        run_state="failed"
        run_reason="mismatch"
      fi
    else
      run_state="failed"
      run_reason="runtime-not-invocable"
    fi

    if [ "$run_state" = "failed" ]; then
      {
        printf 'wasi-conformance: виконання не вдалося (%s), runtime=%s\n' "$run_reason" "$runtime"
        printf 'expected=%s\n' "$expected"
        printf 'actual=%s\n' "${actual}"
        grep -vE '^$' "$tmp/run.err" 2>/dev/null | head -n 5
      } >&2
    fi
  fi
fi

if [ "$run_state" = "failed" ]; then
  summary execution-failed "${common_fields[@]}" "imports=$imports_count" \
    "run=failed" "reason=$run_reason" "runtime=${runtime:-none}" "exit=3"
  exit 3
fi

summary ok "${common_fields[@]}" "imports=$imports_count" \
  "run=$run_state" "reason=$run_reason" "runtime=${runtime:-none}" "exit=0"
exit 0
