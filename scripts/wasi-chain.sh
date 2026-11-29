#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-Volnist
#
# Наскрізний ланцюг доказу WASI: один виклик на один `.wasm`.
#
# Навіщо: у екосистемі є всі частини — профіль імпортів, перевіряч, рушій,
# генератор записів, перевірка записів і зведення прогалин — але ніде не
# записано, у якому порядку їх викликає мовна лінія. Кожна лінія (SENS, CML,
# WSM OS Lisp, FPC) вигадувала цю послідовність заново, і дві з них подали
# записи з дефектами, які письмовий ланцюг зловив би: абсолютні шляхи пісочниці
# в полях артефакту й порожній allowlist, що читається як «нічого не треба».
#
# Ланцюг робить рівно п'ять кроків, у цьому порядку, і зупиняється на першому,
# який не пройшов:
#
#   1. перевірка профілю  — `scripts/wasi-conformance.sh --no-run`: модуль проти
#      рівня профілю, плюс чесний стан `ratified`;
#   2. порівняння виконання — `scripts/wasi-run.sh`: stdout під першим наявним
#      рушієм проти очікуваного рядка;
#   3. генерація запису   — `tools/wasi_record_from_wasm.py` з репозиторію
#      `juv4uk/ecosystem`, далі заповнення полів, які інструмент навмисно не
#      вигадує (`oracle`, `baseline`, `witness`);
#   4. перевірка запису   — сканер шляхів `schemas/test_record_paths.py` і
#      перевірка `tools/wasi_evidence.py check` (обоє з екосистеми);
#   5. зведення прогалин  — `tools/wasi_gap_summary.py` на каталозі запису.
#
# Якщо репозиторію екосистеми немає в дереві, ланцюг **зупиняється перед кроком
# 3** і каже це вголос: запис не створюється, бо запис без інструмента — це
# вигадка, а не доказ.
#
# Вжиток:
#   wasi-chain.sh <module.wasm> --expected 'рядок' --oracle 'хто оракул' \
#                 --baseline 'що еталон' [--tier witness|collector] \
#                 [--ecosystem <тека>] [--out <файл.json>] [--stdin 'текст'] \
#                 [--owner 'хто веде лінію'] [--issue N] [--source-sha <40 hex>] \
#                 [--toolchain <назва>] [--toolchain-version <версія>] \
#                 [--runtime-version <рядок>] [--profile <шлях>] [--checker <шлях>]
#                 [--artifact-role compiler-output|method-fixture]
#
# Коди виходу (0–9, 64) описані в docs/wasi-evidence-chain.md; стисло:
#   0 — ланцюг пройдено;  1 — профіль відхилив модуль;  2 — модуль нечитабельний;
#   3 — виконання не збіглося;  4 — немає/суперечливий профіль;
#   5 — зупинка перед кроком 3: інструментів екосистеми немає;
#   6 — крок 3 не створив запис;  7 — запис не пройшов перевірку;
#   8 — зведення прогалин не виконалося;  9 — немає рушія WASI;  64 — погане
#   використання.
#
# Межа: ланцюг доводить, що модуль відповідає **цьому знімку** профілю, що він
# дає очікуваний рядок на **одному** вході й що запис про це проходить перевірку
# записів. Він не доводить поведінки на інших входах, згоди з оракулом на
# корпусі, прав, які господар справді видає, і походження артефакту.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"

usage() {
  cat >&2 <<'USAGE'
usage: wasi-chain.sh <module.wasm> [options]

  --expected <line>          очікуваний stdout; без нього крок 2 не порівнює
  --stdin <text>             текст, поданий модулеві на stdin
  --tier <name>              рівень профілю (типово: witness)
  --profile <path>           профіль (типово: знаходить wasi-conformance.sh)
  --checker <path>           перевіряч імпортів (типово: scripts/wasi-check-imports.py)
  --ecosystem <dir>          чекаут juv4uk/ecosystem (типово: $WASI_ECOSYSTEM, далі ../ecosystem)
  --out <file>               шлях запису (типово: evidence/wasi-chain/<ім'я>.json)
  --owner <text>             хто веде лінію (типово: wsm-lazarus agent)
  --issue <n>                номер задачі (типово: 75)
  --source-sha <40 hex>      коміт джерела (типово: git rev-parse HEAD)
  --toolchain <name>         типово: python-generator
  --toolchain-version <ver>  типово: wasi/make-fixtures.py
  --artifact-role <role>    типово: method-fixture; compiler-output — лише для реального toolchain output
  --runtime-version <text>   переписати версію рушія, зняту з самого рушія
  --oracle <text>            обов'язково для кроку 3: хто оракул цього рядка
  --baseline <text>          обов'язково для кроку 3: що еталон, який не знято
  -h, --help                 ця довідка
USAGE
}

die_usage() {
  printf 'wasi-chain: %s\n' "$*" >&2
  usage
  exit 64
}

# Один машинозчитуваний рядок на кожен присудок. Поля розділені '|'.
verdict() {
  local state="$1"
  shift
  local line="WASI-CHAIN|$state"
  local field
  for field in "$@"; do
    line="$line|$field"
  done
  printf '%s\n' "$line"
}

# Зупинка: причина, крок і код в одному місці, щоб «упало» завжди називало крок.
stop() {
  local step="$1" name="$2" code="$3" reason="$4" note="$5"
  printf 'wasi-chain: крок %s (%s) не пройдено: %s\n' "$step" "$name" "$note" >&2
  verdict stopped "step=$step" "name=$name" "reason=$reason" "exit=$code"
  exit "$code"
}

module=""
tier="witness"
expected=""
stdin_text=""
profile=""
checker=""
ecosystem="${WASI_ECOSYSTEM:-}"
out=""
owner="wsm-lazarus agent"
issue="75"
source_sha=""
toolchain="python-generator"
toolchain_version="wasi/make-fixtures.py"
artifact_role="method-fixture"
runtime_version=""
oracle=""
baseline=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --expected)          [ "$#" -ge 2 ] || die_usage "--expected без значення"; expected="$2"; shift 2 ;;
    --expected=*)        expected="${1#*=}"; shift ;;
    --stdin)             [ "$#" -ge 2 ] || die_usage "--stdin без значення"; stdin_text="$2"; shift 2 ;;
    --stdin=*)           stdin_text="${1#*=}"; shift ;;
    --tier)              [ "$#" -ge 2 ] || die_usage "--tier без значення"; tier="$2"; shift 2 ;;
    --tier=*)            tier="${1#*=}"; shift ;;
    --profile)           [ "$#" -ge 2 ] || die_usage "--profile без значення"; profile="$2"; shift 2 ;;
    --profile=*)         profile="${1#*=}"; shift ;;
    --checker)           [ "$#" -ge 2 ] || die_usage "--checker без значення"; checker="$2"; shift 2 ;;
    --checker=*)         checker="${1#*=}"; shift ;;
    --ecosystem)         [ "$#" -ge 2 ] || die_usage "--ecosystem без значення"; ecosystem="$2"; shift 2 ;;
    --ecosystem=*)       ecosystem="${1#*=}"; shift ;;
    --out)               [ "$#" -ge 2 ] || die_usage "--out без значення"; out="$2"; shift 2 ;;
    --out=*)             out="${1#*=}"; shift ;;
    --owner)             [ "$#" -ge 2 ] || die_usage "--owner без значення"; owner="$2"; shift 2 ;;
    --owner=*)           owner="${1#*=}"; shift ;;
    --issue)             [ "$#" -ge 2 ] || die_usage "--issue без значення"; issue="$2"; shift 2 ;;
    --issue=*)           issue="${1#*=}"; shift ;;
    --source-sha)        [ "$#" -ge 2 ] || die_usage "--source-sha без значення"; source_sha="$2"; shift 2 ;;
    --source-sha=*)      source_sha="${1#*=}"; shift ;;
    --toolchain)         [ "$#" -ge 2 ] || die_usage "--toolchain без значення"; toolchain="$2"; shift 2 ;;
    --toolchain=*)       toolchain="${1#*=}"; shift ;;
    --toolchain-version) [ "$#" -ge 2 ] || die_usage "--toolchain-version без значення"; toolchain_version="$2"; shift 2 ;;
    --toolchain-version=*) toolchain_version="${1#*=}"; shift ;;
    --artifact-role)     [ "$#" -ge 2 ] || die_usage "--artifact-role без значення"; artifact_role="$2"; shift 2 ;;
    --artifact-role=*)   artifact_role="${1#*=}"; shift ;;
    --runtime-version)   [ "$#" -ge 2 ] || die_usage "--runtime-version без значення"; runtime_version="$2"; shift 2 ;;
    --runtime-version=*) runtime_version="${1#*=}"; shift ;;
    --oracle)            [ "$#" -ge 2 ] || die_usage "--oracle без значення"; oracle="$2"; shift 2 ;;
    --oracle=*)          oracle="${1#*=}"; shift ;;
    --baseline)          [ "$#" -ge 2 ] || die_usage "--baseline без значення"; baseline="$2"; shift 2 ;;
    --baseline=*)        baseline="${1#*=}"; shift ;;
    -h|--help)           usage; exit 0 ;;
    -)                   die_usage "«-» як модуль не підтримується: потрібен шлях до файлу" ;;
    -*)                  die_usage "невідомий ключ: $1" ;;
    *)                   [ -z "$module" ] || die_usage "зайвий аргумент: $1"; module="$1"; shift ;;
  esac
done

[ -n "$module" ] || die_usage "немає шляху до модуля"
case "$artifact_role" in
  compiler-output|method-fixture) ;;
  *) die_usage "неприпустимий --artifact-role: $artifact_role" ;;
esac
case "$tier" in *[!A-Za-z0-9_-]*) die_usage "неприпустимий рівень: $tier" ;; esac
command -v python3 >/dev/null 2>&1 || die_usage "немає python3: перевіряч імпортів і генератор записів написані на ньому"

printf '== крок 1/5: перевірка профілю (tier=%s)\n' "$tier"
conformance_args=("$module" --tier "$tier" --no-run)
[ -z "$profile" ] || conformance_args+=(--profile "$profile")
[ -z "$checker" ] || conformance_args+=(--checker "$checker")
bash "$here/wasi-conformance.sh" "${conformance_args[@]}"
code=$?
case "$code" in
  0) verdict step=1 name=profile-check verdict=ok "tier=$tier" ;;
  1) stop 1 profile-check 1 refused "модуль оголошує імпорт, якого рівень не допускає" ;;
  2) stop 1 profile-check 2 unreadable "файл не читається або не є ядровим wasm-модулем" ;;
  3) stop 1 profile-check 3 conformance-execution-failed "крок 1 не мав виконувати модуль, але присудок — execution-failed" ;;
  4) stop 1 profile-check 4 profile-missing "немає знімка профілю або він суперечить сам собі" ;;
  *) stop 1 profile-check 64 setup-error "точка входу conformance повернула код $code" ;;
esac

printf '\n== крок 2/5: порівняння виконання\n'
runtime=""
for candidate in wasmtime wasmer wasm3 node; do
  if command -v "$candidate" >/dev/null 2>&1; then runtime="$candidate"; break; fi
done
if [ -z "$runtime" ]; then
  verdict step=2 name=execution verdict=no-runtime
  stop 2 execution 9 no-runtime "немає жодного рушія WASI (wasmtime, wasmer, wasm3, node); запис назвав би рушій, якого не було"
fi
if [ -z "$runtime_version" ]; then
  runtime_version="$("$runtime" --version 2>/dev/null | head -n1)"
  [ -n "$runtime_version" ] || runtime_version="unknown"
fi
if [ -z "$expected" ]; then
  verdict step=2 name=execution verdict=skipped "reason=no-expected-line" "runtime=$runtime"
  executed="no"
else
  bash "$here/wasi-run.sh" "$module" "$expected" "$stdin_text"
  code=$?
  case "$code" in
    0) verdict step=2 name=execution verdict=ok "runtime=$runtime" ;;
    1) stop 2 execution 3 mismatch "stdout не збігається з очікуваним рядком" ;;
    2) stop 2 execution 9 no-runtime "рушія немає" ;;
    3) stop 2 execution 3 runtime-not-invocable "рушій є, але модуль не запустився" ;;
    64) stop 2 execution 64 usage "wasi-run.sh відхилив виклик" ;;
    *) stop 2 execution 3 runtime-failed "wasi-run.sh повернув код $code" ;;
  esac
  executed="yes"
fi

printf '\n== крок 3/5: генерація запису (інструменти juv4uk/ecosystem)\n'
if [ -z "$ecosystem" ] && [ -d "$root/../ecosystem" ]; then
  ecosystem="$(cd "$root/../ecosystem" && pwd)"
fi
generator=""
[ -n "$ecosystem" ] && generator="$ecosystem/tools/wasi_record_from_wasm.py"
if [ -z "$generator" ] || [ ! -f "$generator" ]; then
  verdict step=3 name=record verdict=stopped "reason=ecosystem-missing" "ecosystem=${ecosystem:-none}"
  stop 3 record 5 ecosystem-missing "інструментів екосистеми немає (${ecosystem:-тека не вказана}); запис не створено, щоб не вигадувати його"
fi
if [ -z "$oracle" ] || [ -z "$baseline" ]; then
  stop 3 record 64 missing-oracle-or-baseline "крок 3 потребує --oracle і --baseline: генератор навмисно їх не вигадує, а лінія мусить їх назвати"
fi

# Шлях артефакту в записі мусить бути відтворюваним читачем. Абсолютний шлях
# пісочниці зникає разом із нею, тому все, що лежить у репозиторії, зводимо до
# шляху від кореня. Те, що звести не вдалося, лишається як є — і крок 4 це
# назве, а не пропустить.
artifact_for_record="$(python3 - "$root" "$module" <<'PY'
import os
import sys

root = os.path.realpath(sys.argv[1])
module = os.path.realpath(sys.argv[2])
try:
    if os.path.commonpath([root, module]) == root:
        print(os.path.relpath(module, root))
except ValueError:
    pass
PY
)"
[ -n "$artifact_for_record" ] || artifact_for_record="$module"
printf 'WASI-CHAIN|step=3|artifact-path|%s\n' "$artifact_for_record"

[ -n "$source_sha" ] || source_sha="$(git -C "$root" rev-parse HEAD 2>/dev/null)"
[ -n "$source_sha" ] || stop 3 record 64 no-source-sha "не вдалося зняти коміт джерела; передайте --source-sha"

profile_file="$profile"
if [ -z "$profile_file" ]; then
  if [ -f "$here/wasi-profile.snapshot.json" ]; then
    profile_file="$here/wasi-profile.snapshot.json"
  else
    profile_file="$root/wasi/wasi-profile.snapshot.json"
  fi
fi
# Allowlist запису береться з рівня профілю — це єдиний перелік, який ланцюг
# справді перевірив на кроці 1. Фактичний grant господаря не вимірюється, і це
# названо в gaps запису.
allowlist="$(python3 - "$profile_file" "$tier" <<'PY'
import json
import sys

profile = json.load(open(sys.argv[1], encoding="utf-8"))
tier = sys.argv[2]
tiers = profile.get("tiers") or {}
if tier not in tiers:
    sys.exit(f"немає рівня {tier} у профілі {sys.argv[1]}")
module_name = profile["import_module"]
print(" ".join(f"{module_name}.{name}" for name in sorted(tiers[tier]["allowed"])))
PY
)" || stop 3 record 64 no-tier-allowlist "не вдалося зняти allowlist рівня з профілю"
# shellcheck disable=SC2206  # токени allowlist перевірені граматикою генератора
allowlist_tokens=($allowlist)

if [ -z "$out" ]; then
  base="$(basename "$module")"
  out="$root/evidence/wasi-chain/${base%.wasm}.json"
fi
mkdir -p "$(dirname "$out")" || stop 3 record 6 no-output-dir "не вдалося створити каталог для запису"

temporary="$(mktemp "${TMPDIR:-/tmp}/wasi-chain-record.XXXXXX")"
trap 'rm -f "$temporary"' EXIT HUP INT TERM

python3 "$generator" "$artifact_for_record" \
  --repository "juv4uk/wsm-lazarus" \
  --issue "$issue" \
  --owner "$owner" \
  --source-sha "$source_sha" \
  --preview preview1 \
  --artifact-role "$artifact_role" \
  --toolchain "$toolchain" \
  --toolchain-version "$toolchain_version" \
  --runtime "$runtime" \
  --runtime-version "$runtime_version" \
  --allowlist "${allowlist_tokens[@]}" > "$temporary"
code=$?
[ "$code" -eq 0 ] || stop 3 record 6 generator-failed "tools/wasi_record_from_wasm.py повернув код $code"

# Генератор лишає порожніми поля, які є твердженнями лінії: хто оракул, що
# еталон, і що саме виконано. Ланцюг не вигадує їх — він бере їх із виклику й
# замінює «not measured» на точне джерело, щоб gaps не суперечили запису.
python3 - "$temporary" "$oracle" "$baseline" "$executed" "$tier" "$artifact_for_record" <<'PY' || stop 3 record 6 fill-failed "не вдалося заповнити поля оракула й еталона"
import json
import sys

path, oracle, baseline, executed, tier, artifact_path = sys.argv[1:7]
record = json.load(open(path, encoding="utf-8"))

filled = (
    "witness.expected_exit:",
    "witness.observed_exit:",
    "oracle.authority:",
    "oracle.agrees:",
    "baseline.unchanged:",
    "baseline.evidence:",
)
record["gaps"] = [gap for gap in record.get("gaps", []) if not gap.startswith(filled)]

record["witness"]["path"] = artifact_path
record["witness"]["expected_exit"] = 0
record["oracle"]["authority"] = oracle
record["baseline"]["path"] = baseline
record["baseline"]["unchanged"] = True
record["oracle"]["agrees"] = executed == "yes"
if executed == "yes":
    record["witness"]["observed_exit"] = 0

record["gaps"].append(
    f"imports.allowlist: узято з рівня '{tier}' знімка профілю; фактичний grant господаря не вимірювався."
)
record["gaps"].append(
    "oracle.authority: названо викликом ланцюга (--oracle); ланцюг її не вимірює і не доводить."
)
record["gaps"].append(
    "baseline.path: названо викликом ланцюга (--baseline); baseline.unchanged=true — це правило схеми, а не вимір."
)
if executed == "yes":
    record["gaps"].append(
        "witness.observed_exit: 0 з кроку 2 (wasi-run.sh); інші входи не перевірялися."
    )
else:
    record["gaps"].append(
        "witness.observed_exit: не виміряно — крок 2 не порівнював виконання (немає --expected)."
    )

with open(path, "w", encoding="utf-8") as handle:
    json.dump(record, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

mv "$temporary" "$out" || stop 3 record 6 cannot-write-record "не вдалося записати $out"
trap - EXIT HUP INT TERM
printf 'WASI-CHAIN|step=3|record=%s|bytes=%s|imports=%s\n' \
  "$out" "$(wc -c < "$out" | tr -d ' ')" "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["imports"]["observed"]))' "$out")"
verdict step=3 name=record verdict=written "record=$out"

printf '\n== крок 4/5: перевірка запису\n'
# 4a — форма шляхів. Правило не переписане тут: беремо сканер екосистеми
# (`schemas/test_record_paths.py`), щоб «відтворювано читачем» означало одне й
# те саме в обох репозиторіях.
python3 - "$out" "$ecosystem" <<'PY'
import importlib.util
import json
import sys

record_path, ecosystem = sys.argv[1:3]
scanner_path = f"{ecosystem}/schemas/test_record_paths.py"
spec = importlib.util.spec_from_file_location("ecosystem_record_paths", scanner_path)
if spec is None or spec.loader is None:
    sys.exit(f"немає сканера шляхів: {scanner_path}")
scanner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scanner)

record = json.load(open(record_path, encoding="utf-8"))
offenders = scanner.absolute_paths(record)
if offenders:
    print("WASI-CHAIN|step=4|paths=refused")
    for offender in offenders:
        print(f"  - {offender}")
    sys.exit(1)
print("WASI-CHAIN|step=4|paths=ok")
PY
code=$?
[ "$code" -eq 0 ] || stop 4 record-check 7 absolute-path "у записі є абсолютний шлях: читач не зможе його відтворити"

# 4b — перевірка запису. JSON Schema потребує jsonschema, якого репозиторій не
# ставить; коли його немає, це сказано вголос, а не пропущено мовчки. Основна
# перевірка — `wasi_evidence.py check`, яка навмисно без залежностей.
if python3 -c 'import jsonschema' >/dev/null 2>&1; then
  python3 "$ecosystem/tools/wasi_records_schema_check.py" "$(dirname "$out")" || stop 4 record-check 7 schema-violation "запис не відповідає схемі"
  verdict step=4 name=schema verdict=ok "validator=jsonschema"
else
  verdict step=4 name=schema verdict=unverified "reason=no-jsonschema"
fi
python3 "$ecosystem/tools/wasi_evidence.py" check "$out" || stop 4 record-check 7 record-invalid "wasi_evidence.py check назвав проблеми вище"
verdict step=4 name=record-check verdict=ok "record=$out"

printf '\n== крок 5/5: зведення прогалин\n'
python3 "$ecosystem/tools/wasi_gap_summary.py" "$(dirname "$out")" || stop 5 gap-summary 8 gap-summary-failed "wasi_gap_summary.py не виконався"

printf '\n'
verdict ok "steps=5" "tier=$tier" "runtime=$runtime" "record=$out"
exit 0
