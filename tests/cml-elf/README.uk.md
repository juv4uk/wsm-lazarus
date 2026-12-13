# ELF від чужого компілятора (cml) для перевірки `senself2pe --будь-який`

Чотири програми `.lisp` зібрано `cml-compile x86-elf` (репозиторій `juv4uk/cml`, коміт `dc3f785`,
`external/sens` = `a1438816`). Це ET_EXEC з однією RX PT_LOAD і без section-table, але не SENS-геометрії
`wsm.elfgeometry`, тому для них потрібен «вільний» режим конвертера. Програма пише 8 байтів тегованого
fixnum (значення<<3 | 3) у stdout і завершується кодом значення. `expected.tsv`: назва і очікуване значення.
Перевірка: `scripts/test-win-cml.ps1`.
