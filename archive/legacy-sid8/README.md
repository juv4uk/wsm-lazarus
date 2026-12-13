# Архів: спадковий SID8-стек (НЕ збирається, НЕ виконується)

Contract 12.0 (`external/sens/language-contract.lisp`, `contract-12-legacy-retirement`):
SID8/Sens8/Function8 не мають жодного активного дозволу — семантичного, reader,
compiler, evaluator чи runtime. Історичне походження можна архівувати, але не
виконувати.

Тут лежить колишній M0-острів: `wsm.registry`, `wsm.eval`, `wsm.values`,
`wsm.reader`, `wsm.historical`, їхні тести, `check-sid8-opaque.sh`,
`check-mechanism-budget.sh` і аудит `mechanism-budget.md`. Жоден активний gate,
workflow чи програма від них не залежали (перевірено перед переносом).

Сучасна ідентичність примітивів і форм — точні доменні ключі з pinned
таблиць (`wsm.domain`), доведено `scripts/test-primitives-domain.pas`:
D3 `001` як-є, `010` атом?, `011` решта, `100` перше, `101` тотожне?,
`110` за-умовою, `111` сполучити; D4 `0010` функція, `0011` визначити;
D5 `00100` мітка.

Не повертати ці файли в `src/` чи `scripts/`. Завершення міграції потребує
окремих нативних доказів і рішення власника (див. `AGENTS.md`).
