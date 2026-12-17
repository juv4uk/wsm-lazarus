# Наскрізний ланцюг доказу WASI: від `.wasm` до перевіреного запису

<!-- SPDX-License-Identifier: LicenseRef-VOLNOSTI -->

## Навіщо цей документ

У екосистемі є всі частини ланцюга доказу WASI, і досі не було записано, у якому
порядку їх викликає мовна лінія. Профіль імпортів лежить у
`wasi/wasi-profile.snapshot.json`, перевіряч — у `scripts/wasi-check-imports.lpr` + `scripts/wasiimports.pas`,
точка входу для чужого репозиторію — у `scripts/wasi-conformance.sh`, виконання —
у `scripts/wasi-run.sh`, а генератор, перевірка й зведення записів — у
`juv4uk/ecosystem`. Кожна лінія (SENS, CML, WSM OS Lisp, FPC) збирала з цього
свою послідовність заново, і дві з них подали записи з дефектами, які письмовий
ланцюг зловив би: абсолютні шляхи пісочниці та порожній allowlist.

Цей документ — той ланцюг. Кожна команда в ньому виконана, і під кожною стоїть
реальний вивід із прогону 2026-11-30 у цьому дереві. Ланцюг живе в
`scripts/wasi-chain.sh`: один виклик на один `.wasm`, п'ять кроків, зупинка на
першому, який не пройшов, і назва цього кроку в кожному присудку.

## Один виклик

```bash
bash scripts/wasi-chain.sh wasi/fixtures/witness-ok.wasm \
  --expected 'WASI-WITNESS|ok' \
  --oracle 'wasi/make-fixtures.py — рядок WASI-WITNESS|ok зашитий у генератор' \
  --baseline 'нативний білд того самого коду (WASI-PROBE)'
```

`--expected` — рядок, який модуль мусить надрукувати. `--oracle` і `--baseline` —
твердження лінії, які генератор записів навмисно не вигадує: хто є оракулом цього
рядка і який еталон не знято. Без них крок 3 не починається.

Решта ключів (`--tier`, `--ecosystem`, `--out`, `--owner`, `--issue`,
`--source-sha`, `--toolchain`, `--toolchain-version`, `--profile`, `--checker`)
мають типові значення, описані у `--help`. `--ecosystem` типово береться з
`$WASI_ECOSYSTEM`, далі з `../ecosystem` поряд із цим репозиторієм.

## Ланцюг у п'ять кроків

| крок | що робить | чим | що доводить | чого не доводить |
| :--- | :--- | :--- | :--- | :--- |
| 1 | перевірка профілю | `scripts/wasi-conformance.sh --no-run` | модуль оголошує лише імпорти, дозволені рівнем; стан `ratified` названо вголос | поведінки й того, що хост дасть саме ці права |
| 2 | порівняння виконання | `scripts/wasi-run.sh` | stdout збігається під Wasmtime; pinned acceptance окремо вимагає точний pin | поведінки на інших входах; згоди з оракулом на корпусі |
| 3 | генерація запису | `tools/wasi_record_from_wasm.py` з `juv4uk/ecosystem` | шістнадцять полів заповнені виміром або названі в `gaps` | що оракул справжній, що еталон не знято, що grant господаря такий |
| 4 | перевірка запису | сканер шляхів і `tools/wasi_evidence.py check` | запис відтворюваний читачем і не суперечить сам собі | що вміст запису правдивий — лише що він небрехливий за формою |
| 5 | зведення прогалин | `tools/wasi_gap_summary.py` | спільні перешкоди видно як одну | нічого про сам модуль |

### Крок 1 — перевірка профілю

Точка входу `wasi-conformance.sh` з `--no-run` друкує стан профілю, кличе
перевіряч імпортів і **не** виконує модуль: виконання — це крок 2, і змішувати
їх не можна, бо різні коди виходу ведуть до різних дій.

```bash
bash scripts/wasi-conformance.sh wasi/fixtures/witness-ok.wasm --tier witness --no-run
```

```
WASI-PROFILE|version=v0|status=proposal-awaiting-owner-ratification|ratified=false|honest=yes|commit=486de53|path=/scratch/work/wsm-lazarus/wasi/wasi-profile.snapshot.json
wasi-conformance: профіль v0 — status=proposal-awaiting-owner-ratification, ratified=false. Це не ратифікований контракт; перевірка нижче означає лише «відповідає цьому знімку».
WASI-IMPORTS|ok|tier=witness|imports=2
WASI-CONFORMANCE|ok|tier=witness|profile=v0|ratified=false|honest=yes|imports=2|run=skipped|reason=disabled|runtime=none|exit=0
```

Код виходу 0.

**Що доводить.** Модуль оголошує рівно два імпорти, і обидва входять у рівень
`witness` (`fd_write`, `proc_exit`). Профіль — це **пропозиція**: `ratified=false`
надруковано в кожному рядку, а не лише в документі, тому `exit=0` означає
«відповідає цьому знімку», а не «відповідає ратифікованому контракту».

**Чого не доводить.** Перевіряються **оголошення** імпортів, не поведінка. Модуль
може відповідати профілю і все одно брехати у виводі — саме тому існує другий
модуль-фікстура, який профіль відхиляє, хоч він і запускається. Крім того, ніщо
тут не доводить, що господар справді видасть модулеві ці права.

### Крок 2 — порівняння виконання

Цей транскрипт — історичне свідчення прогону 2026-11-30 старою версією runner-а.
Той runner дозволяв Node shim і автоматичний вибір рушія; це не acceptance за чинним
контрактом. Саме тому результат збережено як історію, а не перепозначено заднім числом.

```
WASI-RUN|ok|runtime=node|WASI-WITNESS|ok
```

Поточний `wasi-run.sh` має два розрізнені режими:

- `WASI_MODE=exploratory` (типовий): детерміновано запускає лише `wasmtime`, показує
  точну версію та `pin=NOT_VERIFIED`; такий результат не є pinned acceptance.
- `WASI_MODE=acceptance`: вимагає явні `WASI_RUNTIME=wasmtime` і `WASI_PIN=51.0.0`;
  будь-яка інша версія відхиляється.

```bash
WASI_MODE=acceptance WASI_RUNTIME=wasmtime WASI_PIN=51.0.0 \
  bash scripts/wasi-run.sh wasi/fixtures/witness-ok.wasm 'WASI-WITNESS|ok'
```

Очікуваний stdout задається рядком (додається рівно один LF), файлом (побайтовий
збіг) або `-` (очікувані байти читаються зі stdin runner-а). Очікуваний guest exit
задається четвертим позиційним аргументом або `WASI_EXPECTED_EXIT`; підтриманий
діапазон — 0..125. Коди 126..255 зарезервовано, щоб не змішувати guest exit із
signal/abort статусами Wasmtime. `WASI_STDIN_FILE` задає окремий stdin гостя.
Fake-runtime тести перевіряють лише контракт runner-а, а не реальне WASI виконання,
імпорти чи capability grants.

**Що доводить.** Модуль справді виконується під WASI Preview 1 і друкує рівно
очікуваний рядок. Без цього кроку «фікстура відповідає профілю» означало б лише
«перевірка її приймає».

**Чого не доводить.** Один рядок на одному вході. Інший вхід, інша гілка, інший
режим помилки — поза перевіркою. Рівність рядка не доводить правильності
програми, лише те, що вона не змінилася на цьому вході. Рушій запускається як є:
без таймаута й без ліміту пам'яті.

Якщо рушія немає взагалі, ланцюг **зупиняється** з кодом 9 і не створює запис:
запис назвав би рушій, якого не було. Це свідоме рішення, а не недогляд.

### Крок 3 — генерація запису

Генератор живе в `juv4uk/ecosystem` і не переписаний тут: другий генератор того
самого запису — це та сама дуплікація, за яку екосистема вже платить.

```bash
python3 ../ecosystem/tools/wasi_record_from_wasm.py wasi/fixtures/witness-ok.wasm \
    --repository juv4uk/wsm-lazarus --issue 75 --owner "wsm-lazarus agent" \
    --source-sha 56853fa541bd5874fdd19426fabe99ceea6790b8 --preview preview1 \
    --toolchain python-generator --toolchain-version wasi/make-fixtures.py \
    --runtime node --runtime-version v20.20.2 \
    --allowlist wasi_snapshot_preview1.fd_read wasi_snapshot_preview1.fd_write wasi_snapshot_preview1.proc_exit \
    > /tmp/wasi-chain-step3.json
```

Код виходу 0. Ось що генератор справді пише:

```bash
cat /tmp/wasi-chain-step3.json
```

```json
{
  "record_id": "wsm-lazarus-preview1-20261129220941",
  "timestamp": "2026-11-29T22:09:41Z",
  "repository": "juv4uk/wsm-lazarus",
  "issue": 75,
  "owner": "wsm-lazarus agent",
  "source_sha": "56853fa541bd5874fdd19426fabe99ceea6790b8",
  "wasi_preview": "preview1",
  "target_triple": "wasm32-wasip1",
  "toolchain": {
    "name": "python-generator",
    "version": "wasi/make-fixtures.py"
  },
  "runtime": {
    "name": "node",
    "version": "v20.20.2"
  },
  "artifact": {
    "bytes": 189,
    "path": "wasi/fixtures/witness-ok.wasm",
    "identity_policy": "digest",
    "sha256": "a7dca21a22618a66fe5ebb6c6cde19b480ef6e4b7d56eae40ada1f3c561c1231"
  },
  "imports": {
    "allowlist": [
      "wasi_snapshot_preview1.fd_read",
      "wasi_snapshot_preview1.fd_write",
      "wasi_snapshot_preview1.proc_exit"
    ],
    "observed": [
      "wasi_snapshot_preview1.fd_write",
      "wasi_snapshot_preview1.proc_exit"
    ],
    "enumeration_command": "python3 prototypes/wasi_capability/wasm_imports.py wasi/fixtures/witness-ok.wasm"
  },
  "witness": {
    "path": "",
    "expected_exit": 0
  },
  "oracle": {
    "authority": "",
    "agrees": false
  },
  "negative_tests": [],
  "baseline": {
    "path": "",
    "unchanged": false
  },
  "gaps": [
    "witness.expected_exit: not measured by this tool - state it by hand",
    "witness.observed_exit: not measured by this tool - state it by hand",
    "oracle.authority: not measured by this tool - state it by hand",
    "oracle.agrees: not measured by this tool - state it by hand",
    "baseline.unchanged: not measured by this tool - state it by hand",
    "baseline.evidence: not measured by this tool - state it by hand",
    "negative_tests: not measured by this tool - state it by hand"
  ]
}
```

`witness.path`, `oracle.authority` і `baseline.path` порожні не випадково: це
твердження лінії, і генератор відмовляється їх вигадувати. Ланцюг робить те саме,
що зробив би виконавець руками, але з виклику: бере `--oracle` і `--baseline`,
ставить `witness.path` = шлях артефакту, `witness.observed_exit` = 0 (тільки якщо
крок 2 справді збігся), `oracle.agrees` = `true` (тільки тоді) і `baseline.unchanged`
= `true` (це правило схеми: WASI не скасовує шляхи UEFI/QEMU). Кожне з цих
заповнень замінене в `gaps` на точне джерело — «названо викликом», «правило схеми»,
«з кроку 2» — щоб `gaps` не суперечили запису.

**Allowlist** ланцюг бере з рівня профілю (`tiers.<tier>.allowed`), бо це єдиний
перелік, який крок 1 справді перевірив. Фактичний grant господаря не
вимірюється, і це названо в `gaps` запису.

**Що доводить.** Запис містить виміряне: sha256 і розмір артефакту, знятий
інвентар імпортів, команду інвентаризації, preview і triple, рушій і його версію.

**Чого не доводить.** Що оракул справжній, що еталон не знято, що модуль зібрано
з цього джерела закріпленим інструментом. `source_sha` — це коміт, який ланцюг
зняв із `git rev-parse HEAD`, а не доказ, що `.wasm` походить із нього.

### Крок 4 — перевірка запису

Перевірка складається з двох частин, і обидві потрібні.

**4a. Форма шляхів.** Правило не переписане в ланцюгу: береться сканер
екосистеми `schemas/test_record_paths.py`, щоб «відтворювано читачем» означало
одне й те саме в обох репозиторіях.

```bash
python3 - <<'PY'
import importlib.util, json
spec = importlib.util.spec_from_file_location(
    "record_paths", "../ecosystem/schemas/test_record_paths.py")
scanner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scanner)
record = json.load(open("evidence/wasi-chain/witness-ok.json", encoding="utf-8"))
print(f"absolute paths: {scanner.absolute_paths(record)}")
PY
```

```
absolute paths: []
```

Код виходу 0.

**4b. Перевірка запису.** `wasi_evidence.py check` — перевірка без сторонніх
залежностей, навмисно на голому Python 3.

```bash
python3 ../ecosystem/tools/wasi_evidence.py check evidence/wasi-chain/witness-ok.json
```

```
evidence/wasi-chain/witness-ok.json: ok
```

Код виходу 0.

JSON Schema (`schemas/wasi-evidence-v0.schema.json`) потребує пакета `jsonschema`,
якого цей репозиторій не ставить і не має ставити: залежність, яку треба
встановлювати перед перевіркою, перетворює перевірку на пропущену перевірку.
Коли `jsonschema` є, ланцюг додатково проганяє
`tools/wasi_records_schema_check.py`; коли його немає, він каже це вголос:

```
WASI-CHAIN|step=4|name=schema|verdict=unverified|reason=no-jsonschema
```

`unverified` — це не «ok» і не «failed». Це третій стан, і він надрукований, щоб
його не можна було прочитати як зелене світло.

**Що доводить.** Запис має всі шістнадцять обов'язкових полів, не містить
заглушок (`—`, `ЗАПОВНИТИ`, нульовий sha256), не має спостережених імпортів поза
allowlist, не має абсолютних шляхів у полях, які читач мусить розв'язати, і його
`preview`/`triple` узгоджені.

**Чого не доводить.** Що записані твердження правдиві. Перевірка читає JSON, а не
світ: `oracle.agrees: true`, поставлене ланцюгом, вона приймає на віру.

### Крок 5 — зведення прогалин

```bash
python3 ../ecosystem/tools/wasi_gap_summary.py evidence/wasi-chain
```

```
1 record(s), 5 topic(s)

[одна лінія] baseline — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: baseline.path: названо викликом ланцюга (--baseline); baseline.unchanged=true — це правило схеми, а не вимір.

[одна лінія] imports — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: imports.allowlist: узято з рівня 'witness' знімка профілю; фактичний grant господаря не вимірювався.
    juv4uk/wsm-lazarus: witness.observed_exit: 0 з кроку 2 (wasi-run.sh); інші входи не перевірялися.

[одна лінія] negative_tests — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: negative_tests: not measured by this tool - state it by hand

[одна лінія] oracle — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: oracle.authority: названо викликом ланцюга (--oracle); ланцюг її не вимірює і не доводить.

[одна лінія] witness — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: imports.allowlist: узято з рівня 'witness' знімка профілю; фактичний grant господаря не вимірювався.
    juv4uk/wsm-lazarus: witness.observed_exit: 0 з кроку 2 (wasi-run.sh); інші входи не перевірялися.

Жодна тема не згадана двома лініями.
```

Код виходу 0.

**Що доводить.** Прогалини одного запису згруповані за полями схеми. Коли записів
стане п'ять, цей самий вивід покаже, яка перешкода спільна — і саме вона перша в
черзі координації.

**Чого не доводить.** Нічого про модуль. Це зведення того, що запис **не**
доводить.

## Той самий ланцюг одним викликом

```
$ bash scripts/wasi-chain.sh wasi/fixtures/witness-ok.wasm \
    --expected 'WASI-WITNESS|ok' \
    --oracle 'wasi/make-fixtures.py — рядок WASI-WITNESS|ok зашитий у генератор' \
    --baseline 'нативний білд того самого коду (WASI-PROBE)'
== крок 1/5: перевірка профілю (tier=witness)
WASI-PROFILE|version=v0|status=proposal-awaiting-owner-ratification|ratified=false|honest=yes|commit=486de53|path=/scratch/work/wsm-lazarus/wasi/wasi-profile.snapshot.json
wasi-conformance: профіль v0 — status=proposal-awaiting-owner-ratification, ratified=false. Це не ратифікований контракт; перевірка нижче означає лише «відповідає цьому знімку».
WASI-IMPORTS|ok|tier=witness|imports=2
WASI-CONFORMANCE|ok|tier=witness|profile=v0|ratified=false|honest=yes|imports=2|run=skipped|reason=disabled|runtime=none|exit=0
WASI-CHAIN|step=1|name=profile-check|verdict=ok|tier=witness

== крок 2/5: порівняння виконання
WASI-RUN|ok|runtime=node|WASI-WITNESS|ok
WASI-CHAIN|step=2|name=execution|verdict=ok|runtime=node

== крок 3/5: генерація запису (інструменти juv4uk/ecosystem)
WASI-CHAIN|step=3|artifact-path|wasi/fixtures/witness-ok.wasm
WASI-CHAIN|step=3|record=/scratch/work/wsm-lazarus/evidence/wasi-chain/witness-ok.json|bytes=2133|imports=2
WASI-CHAIN|step=3|name=record|verdict=written|record=/scratch/work/wsm-lazarus/evidence/wasi-chain/witness-ok.json

== крок 4/5: перевірка запису
WASI-CHAIN|step=4|paths=ok
WASI-CHAIN|step=4|name=schema|verdict=unverified|reason=no-jsonschema
/scratch/work/wsm-lazarus/evidence/wasi-chain/witness-ok.json: ok
WASI-CHAIN|step=4|name=record-check|verdict=ok|record=/scratch/work/wsm-lazarus/evidence/wasi-chain/witness-ok.json

== крок 5/5: зведення прогалин
1 record(s), 5 topic(s)

[одна лінія] baseline — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: baseline.path: названо викликом ланцюга (--baseline); baseline.unchanged=true — це правило схеми, а не вимір.

[одна лінія] imports — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: imports.allowlist: узято з рівня 'witness' знімка профілю; фактичний grant господаря не вимірювався.
    juv4uk/wsm-lazarus: witness.observed_exit: 0 з кроку 2 (wasi-run.sh); інші входи не перевірялися.

[одна лінія] negative_tests — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: negative_tests: not measured by this tool - state it by hand

[одна лінія] oracle — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: oracle.authority: названо викликом ланцюга (--oracle); ланцюг її не вимірює і не доводить.

[одна лінія] witness — ліній: 1 (juv4uk/wsm-lazarus)
    juv4uk/wsm-lazarus: imports.allowlist: узято з рівня 'witness' знімка профілю; фактичний grant господаря не вимірювався.
    juv4uk/wsm-lazarus: witness.observed_exit: 0 з кроку 2 (wasi-run.sh); інші входи не перевірялися.

Жодна тема не згадана двома лініями.

WASI-CHAIN|ok|steps=5|tier=witness|runtime=node|record=/scratch/work/wsm-lazarus/evidence/wasi-chain/witness-ok.json
EXIT=0
```

Ось запис, який цей прогін залишив:

```
$ cat evidence/wasi-chain/witness-ok.json
{
  "record_id": "wsm-lazarus-preview1-20261129220933",
  "timestamp": "2026-11-29T22:09:33Z",
  "repository": "juv4uk/wsm-lazarus",
  "issue": 75,
  "owner": "wsm-lazarus agent",
  "source_sha": "56853fa541bd5874fdd19426fabe99ceea6790b8",
  "wasi_preview": "preview1",
  "target_triple": "wasm32-wasip1",
  "toolchain": {
    "name": "python-generator",
    "version": "wasi/make-fixtures.py"
  },
  "runtime": {
    "name": "node",
    "version": "v20.20.2"
  },
  "artifact": {
    "bytes": 189,
    "path": "wasi/fixtures/witness-ok.wasm",
    "identity_policy": "digest",
    "sha256": "a7dca21a22618a66fe5ebb6c6cde19b480ef6e4b7d56eae40ada1f3c561c1231"
  },
  "imports": {
    "allowlist": [
      "wasi_snapshot_preview1.fd_read",
      "wasi_snapshot_preview1.fd_write",
      "wasi_snapshot_preview1.proc_exit"
    ],
    "observed": [
      "wasi_snapshot_preview1.fd_write",
      "wasi_snapshot_preview1.proc_exit"
    ],
    "enumeration_command": "python3 prototypes/wasi_capability/wasm_imports.py wasi/fixtures/witness-ok.wasm"
  },
  "witness": {
    "path": "wasi/fixtures/witness-ok.wasm",
    "expected_exit": 0,
    "observed_exit": 0
  },
  "oracle": {
    "authority": "wasi/make-fixtures.py — рядок WASI-WITNESS|ok зашитий у генератор",
    "agrees": true
  },
  "negative_tests": [],
  "baseline": {
    "path": "нативний білд того самого коду (WASI-PROBE)",
    "unchanged": true
  },
  "gaps": [
    "negative_tests: not measured by this tool - state it by hand",
    "imports.allowlist: узято з рівня 'witness' знімка профілю; фактичний grant господаря не вимірювався.",
    "oracle.authority: названо викликом ланцюга (--oracle); ланцюг її не вимірює і не доводить.",
    "baseline.path: названо викликом ланцюга (--baseline); baseline.unchanged=true — це правило схеми, а не вимір.",
    "witness.observed_exit: 0 з кроку 2 (wasi-run.sh); інші входи не перевірялися."
  ]
}
```

`evidence/wasi-chain/` — каталог згенерованих записів, а не закомічених: запис
несе `timestamp` і `source_sha` того коміту, на якому його знято, і закомічений
запис застаріває мовчки. Доказом є прогін, а не файл.

## Той самий ланцюг на модулі, який профіль відхиляє

Цей прогін навмисно падає. Ланцюг, якого ніхто не бачив у відмові, — це
неперевірений ланцюг.

```
$ bash scripts/wasi-chain.sh wasi/fixtures/witness-refused.wasm \
    --expected 'WASI-WITNESS|ok' \
    --oracle 'wasi/make-fixtures.py — рядок WASI-WITNESS|ok зашитий у генератор' \
    --baseline 'нативний білд того самого коду (WASI-PROBE)'
== крок 1/5: перевірка профілю (tier=witness)
WASI-PROFILE|version=v0|status=proposal-awaiting-owner-ratification|ratified=false|honest=yes|commit=486de53|path=/scratch/work/wsm-lazarus/wasi/wasi-profile.snapshot.json
wasi-conformance: профіль v0 — status=proposal-awaiting-owner-ratification, ratified=false. Це не ратифікований контракт; перевірка нижче означає лише «відповідає цьому знімку».
WASI-IMPORTS|refused|tier=witness
  wasi_snapshot_preview1.path_open: імпорт не входить у рівень 'witness' (дозволено: fd_read, fd_write, proc_exit)
WASI-CONFORMANCE|refused|tier=witness|profile=v0|ratified=false|honest=yes|run=skipped|problems=1|first=wasi_snapshot_preview1.path_open: імпорт не входить у рівень 'witness' (дозволено: fd_read, fd_write, proc_exit)|exit=1
wasi-chain: крок 1 (profile-check) не пройдено: модуль оголошує імпорт, якого рівень не допускає
WASI-CHAIN|stopped|step=1|name=profile-check|reason=refused|exit=1
EXIT=1
```

Що тут варто прочитати:

- **`refused`, а не `unreadable`.** Файл цілком читабельний і є ядровим
  модулем — він просто оголошує `path_open`, якого рівень `witness` не допускає.
  Коди 1 і 2 розрізняють «модуль поганий» і «файл не той», бо це різні дії.
- **Ланцюг зупинився на кроці 1 і не пішов далі.** Кроки 2–5 не виконувалися:
  немає сенсу порівнювати вивід модуля, який профіль не приймає, і немає сенсу
  писати про нього запис. У `evidence/wasi-chain/` після цього прогону немає
  `witness-refused.json`.
- **Це той самий модуль, який запускається.** Він друкує `WASI-WITNESS|ok` під
  тим самим рушієм, що й перший, — і саме ця різниця («працює» ≠ «відповідає
  профілю») не ловилася інструментом, який дивиться лише на вивід.

## Коди виходу

Коди різні не для краси: «файл не той», «модуль поганий», «зламане
налаштування» і «даних немає» ведуть до різних дій.

| код | крок | присудок (`WASI-CHAIN\|stopped\|...`) | що робити | спостережено |
| :--- | :--- | :--- | :--- | :--- |
| 0 | — | `WASI-CHAIN\|ok\|steps=5` | нічого | так |
| 1 | 1 | `reason=refused` — модуль оголошує імпорт поза рівнем | прибрати імпорт або змінити рівень; не послаблювати профіль | так |
| 2 | 1 | `reason=unreadable` — файл не читається або не є ядровим модулем | перевірити шлях і те, що артефакт справді `.wasm` | так |
| 3 | 2 | `reason=mismatch` / `runtime-not-invocable` — виконання не збіглося | дивитися `expected=`/`actual=` у виводі `wasi-run.sh` | так |
| 4 | 1 | `reason=profile-missing` — немає знімка профілю або він суперечить собі | покласти `wasi-profile.snapshot.json` поруч із точкою входу | так |
| 5 | 3 | `reason=ecosystem-missing` — інструментів екосистеми немає | склонувати `juv4uk/ecosystem` поруч або передати `--ecosystem`; **запис не створено** | так |
| 6 | 3 | `reason=generator-failed` — генератор записів упав | дивитися stderr генератора; запис не створено | так |
| 7 | 4 | `reason=absolute-path` / `schema-violation` / `record-invalid` | виправити запис; абсолютний шлях означає, що артефакт поза репозиторієм | так |
| 8 | 5 | `reason=gap-summary-failed` — зведення прогалин не виконалося | лагодити інструмент зведення, не запис | так |
| 9 | 2 | `reason=no-runtime` — немає жодного рушія WASI | поставити `wasmtime`, `wasmer`, `wasm3` або `node`; запис не створено | так |
| 64 | 1–3 | `reason=usage` / `missing-oracle-or-baseline` / `no-source-sha` / `no-tier-allowlist` | це не присудок про модуль, а про виклик | так |

Коди 5, 6, 7 і 9 означають, що **запису немає**. Це головне в таблиці: виконавець
не може випадково подати частковий запис, бо частковий запис не пишеться.

## Два дефекти, які вже були в записах

Обидва трапилися з реальними записами мовних ліній, і обидва видно в цьому
дереві: `schemas/wasi-fixtures/records/assembled-from-sens-report.json` і
`synthetic-wsm-os-lisp.json` в екосистемі несуть `"allowlist": []`, а
`schemas/test_record_paths.py` у своєму тесті-вартовому буквально бере
`/scratch/work/wsm-lazarus/wasi/fixtures/witness-ok.wasm` як приклад порушення.

### Дефект 1 — абсолютний шлях пісочниці

Запис називав `artifact.path`, `witness.path` і `imports.enumeration_command` як
`/scratch/work/...` — шлях, який зникає разом із пісочницею автора. Поле виглядало
відтворюваним і було невиконуваним, а це гірше за порожнє поле: порожнє поле
шукають, а неправдиве — ні.

**Ловить крок 4a.** Ланцюг зводить шлях артефакту до шляху від кореня
репозиторію; те, що звести не вдалося (артефакт поза репозиторієм), лишається
абсолютним і падає на сканері шляхів екосистеми. Ось справжній прогін — модуль
скопійовано поза репозиторій:

```
$ bash scripts/wasi-chain.sh /scratch/work/outside/witness-ok.wasm \
    --expected 'WASI-WITNESS|ok' --oracle 'wasi/make-fixtures.py' --baseline 'нативний білд' \
    --out /tmp/wasi-chain-absolute.json
== крок 1/5: перевірка профілю (tier=witness)
WASI-PROFILE|version=v0|status=proposal-awaiting-owner-ratification|ratified=false|honest=yes|commit=486de53|path=/scratch/work/wsm-lazarus/wasi/wasi-profile.snapshot.json
wasi-conformance: профіль v0 — status=proposal-awaiting-owner-ratification, ratified=false. Це не ратифікований контракт; перевірка нижче означає лише «відповідає цьому знімку».
WASI-IMPORTS|ok|tier=witness|imports=2
WASI-CONFORMANCE|ok|tier=witness|profile=v0|ratified=false|honest=yes|imports=2|run=skipped|reason=disabled|runtime=none|exit=0
WASI-CHAIN|step=1|name=profile-check|verdict=ok|tier=witness

== крок 2/5: порівняння виконання
WASI-RUN|ok|runtime=node|WASI-WITNESS|ok
WASI-CHAIN|step=2|name=execution|verdict=ok|runtime=node

== крок 3/5: генерація запису (інструменти juv4uk/ecosystem)
WASI-CHAIN|step=3|artifact-path|/scratch/work/outside/witness-ok.wasm
WASI-CHAIN|step=3|record=/tmp/wasi-chain-absolute.json|bytes=2045|imports=2
WASI-CHAIN|step=3|name=record|verdict=written|record=/tmp/wasi-chain-absolute.json

== крок 4/5: перевірка запису
WASI-CHAIN|step=4|paths=refused
  - artifact.path: /scratch/work/outside/witness-ok.wasm
  - imports.enumeration_command: /scratch/work/outside/witness-ok.wasm
  - witness.path: /scratch/work/outside/witness-ok.wasm
wasi-chain: крок 4 (record-check) не пройдено: у записі є абсолютний шлях: читач не зможе його відтворити
WASI-CHAIN|stopped|step=4|name=record-check|reason=absolute-path|exit=7
EXIT=7
```

Модуль відповідав профілю й дав правильний рядок — і ланцюг усе одно відмовився
визнати запис. Це і є різниця між «прогін вдався» і «доказ придатний».

### Дефект 2 — порожній allowlist

Запис із `"allowlist": []` читається як «модулеві нічого не потрібно», хоч
`observed` у ньому непорожній. Це не формальна дрібниця: саме allowlist каже, які
права господар видав, і порожній перелік при непорожньому інвентарі означає, що
запис суперечить сам собі.

**Ловить крок 4b.** Ось генератор, запущений без `--allowlist` (так виглядав
запис до цього ланцюга), і та сама перевірка, яку робить крок 4b:

```
$ python3 ../ecosystem/tools/wasi_record_from_wasm.py wasi/fixtures/witness-ok.wasm \
    --repository juv4uk/wsm-lazarus --issue 75 --owner "wsm-lazarus agent" \
    --source-sha 56853fa541bd5874fdd19426fabe99ceea6790b8 --preview preview1 \
    --toolchain python-generator --toolchain-version wasi/make-fixtures.py \
    --runtime node --runtime-version v20.20.2 > /tmp/wasi-chain-no-grant.json
EXIT=0
$ python3 -c "import json; r=json.load(open(\"/tmp/wasi-chain-no-grant.json\")); print(r[\"imports\"][\"allowlist\"], r[\"imports\"][\"observed\"])"
[] ['wasi_snapshot_preview1.fd_write', 'wasi_snapshot_preview1.proc_exit']
$ python3 ../ecosystem/tools/wasi_evidence.py check /tmp/wasi-chain-no-grant.json
/tmp/wasi-chain-no-grant.json: 4 problem(s)
  - import not in allowlist: wasi_snapshot_preview1.fd_write
  - import not in allowlist: wasi_snapshot_preview1.proc_exit
  - oracle.authority is required: another line's oracle does not count
  - baseline.unchanged must be true: WASI does not retire UEFI/QEMU paths
EXIT=1
```

Ланцюг не покладається на те, що виконавець згадає про grant: він бере allowlist із
рівня профілю, який крок 1 щойно перевірив. Тому порожнім він бути не може, а
`observed ⊆ allowlist` виконується за побудовою. Два інші рядки цього виводу —
`oracle.authority` і `baseline.unchanged` — це і є ті твердження, які генератор
навмисно не вигадує; саме тому `--oracle` і `--baseline` обов'язкові на кроці 3.

## Що ланцюг усе ще не доводить

- **Поведінку.** Крок 2 перевіряє один рядок на одному вході. Модуль може пройти
  ланцюг і брехати на іншому вході.
- **Згоду з оракулом на корпусі.** `oracle.agrees: true` ставить ланцюг із факту
  збігу рядка; це не звірка з оракулом на наборі входів, і перевірка записів не
  може відрізнити справжній оракул від названого.
- **Права, які господар справді видає.** `imports.allowlist` — це рівень профілю,
  а не виміряний grant. Preopen-каталоги, права дескрипторів і політика пісочниці
  лишаються рішенням господаря.
- **Походження артефакту.** `source_sha` — це `HEAD` того дерева, у якому знято
  запис. Ніщо не доводить, що `.wasm` зібрано з цього коміту закріпленим
  компілятором.
- **Ратифікацію профілю.** `ratified=false` у кожному прогоні. Ланцюг доводить
  відповідність **знімку**, а не контракту.
- **Обмеження часу й пам'яті.** Рушій запускається як є.
- **Повноту `gaps`.** Ланцюг замінює сім рядків «not measured» на точні джерела і
  додає свої; `negative_tests` лишається незаповненим, і це названо, а не
  приховано.
- **JSON Schema.** Без пакета `jsonschema` крок 4b — це `unverified`, а не `ok`.

## Підключення в CI

Ланцюг викликається як звичайний крок; він падає сам, і код виходу називає крок.
У цьому репозиторії він стоїть у `.github/workflows/wasi-target-probe.yml` одразу
після кроку «Run the witness fixture under a real runtime»:

```yaml
      - name: Run the end-to-end evidence chain
        run: |
          set -uo pipefail
          code=0
          bash ./scripts/wasi-chain.sh wasi/fixtures/witness-ok.wasm \
            --expected 'WASI-WITNESS|ok' \
            --oracle 'wasi/make-fixtures.py — рядок WASI-WITNESS|ok зашитий у генератор' \
            --baseline 'нативний білд того самого коду (WASI-PROBE)' \
            --out "$RUNNER_TEMP/wasi-chain-record.json" || code=$?
          case "$code" in
            0) echo "ланцюг пройдено повністю: запис створено й перевірено";;
            5) echo "інструментів екосистеми немає: ланцюг зупинився перед кроком 3, запис не створено";;
            *) echo "ланцюг зупинився на кроці з кодом $code" >&2; exit "$code";;
          esac
```

`juv4uk/ecosystem` приватний, і в цьому CI його немає, тому крок приймає **рівно**
два результати: повний прогін (0) і чесну зупинку перед записом (5). Будь-який
інший код — падіння кроку. Обидві гілки перевірені локально цим самим блоком:

```
$ RUNNER_TEMP=/tmp/runner WASI_ECOSYSTEM=/tmp/no-such-ecosystem bash /tmp/ci-step.sh
== крок 3/5: генерація запису (інструменти juv4uk/ecosystem)
WASI-CHAIN|step=3|name=record|verdict=stopped|reason=ecosystem-missing|ecosystem=/tmp/no-such-ecosystem
wasi-chain: крок 3 (record) не пройдено: інструментів екосистеми немає (/tmp/no-such-ecosystem); запис не створено, щоб не вигадувати його
WASI-CHAIN|stopped|step=3|name=record|reason=ecosystem-missing|exit=5
інструментів екосистеми немає: ланцюг зупинився перед кроком 3, запис не створено
```

З змонтованим деревом екосистеми той самий блок дає:

```
WASI-CHAIN|ok|steps=5|tier=witness|runtime=node|record=/tmp/runner/wasi-chain-record.json
ланцюг пройдено повністю: запис створено й перевірено
```

Зелений крок у CI означає «ланцюг дійшов до тієї межі, до якої міг», а не «запис
створено». Це написано і в коментарі до кроку, щоб наступний читач не прийняв
зелене за доказ запису. Щоб у CI доходило до кроку 5, крок має спершу дістати
`juv4uk/ecosystem` (він приватний, потрібен токен) і передати `--ecosystem`.

## Як перевірити сам ланцюг

Перевірка профілю живе у FPC suite `tests/test-wasi-imports.lpr`; інтеграційні тести chain лишаються в окремому shell/workflow path, а не в новому файлі: ланцюг — це та сама поверхня, що й перевіряч і
точка входу, і окремий модуль розділив би їх штучно.

```bash
bash tests/test-wasi-imports.sh
```

Кожен тест стверджує **крок**, на якому ланцюг зупинився, а не лише код виходу:
відмова профілю (1), нечитабельний модуль (2), розбіжність виводу (3), відсутній
рушій (9), відсутні інструменти екосистеми (5), зламаний генератор (6),
незапитаний оракул (64) і абсолютний шлях у записі (7). Тести, яким потрібен
справжній `juv4uk/ecosystem`, пропускаються, коли його немає в дереві, — а не
підмінюються заглушкою: ланцюг, перевірений на заглушці, перевірений ні на чому.
