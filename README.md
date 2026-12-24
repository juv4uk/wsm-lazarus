<!-- vyshnia-logo -->
<h5 align="center"><samp>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;,-.&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;/&nbsp;&nbsp;,'&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;/&nbsp;&nbsp;/&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;.--'.-'&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;/&nbsp;&nbsp;.&nbsp;&nbsp;\&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;|&nbsp;&nbsp;'&nbsp;.&nbsp;&nbsp;|&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;\&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;/&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;`---'&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;<br>
&nbsp;.-~~~~~~~~~~~~~~~~~~~~~-.<br>
&nbsp;(&nbsp;&nbsp;~&nbsp;&nbsp;~&nbsp;&nbsp;~&nbsp;&nbsp;~&nbsp;&nbsp;~&nbsp;&nbsp;~&nbsp;&nbsp;~&nbsp;&nbsp;)<br>
&nbsp;`-.__.-~~-.__.-~~-.__.--'<br>
&nbsp;|&nbsp;&nbsp;*&nbsp;&nbsp;.&nbsp;&nbsp;*&nbsp;&nbsp;.&nbsp;&nbsp;*&nbsp;&nbsp;.&nbsp;&nbsp;*&nbsp;&nbsp;|<br>
&nbsp;|=======================|<br>
&nbsp;|&nbsp;&nbsp;.&nbsp;&nbsp;*&nbsp;&nbsp;.&nbsp;&nbsp;*&nbsp;&nbsp;.&nbsp;&nbsp;*&nbsp;&nbsp;.&nbsp;&nbsp;|<br>
&nbsp;|_______________________|
</samp></h5>

# wsm-lazarus — нативна система SENS на Free Pascal

**Автор · Author:** [AHAPXICT](https://github.com/juv4uk)

> **Виправлення атрибуції · Attribution correction:** Машина або програмний інструмент не визнаються автором чи співавтором; докладна декларація й аудит історичних записів — [AUTHORSHIP-CORRECTION.md](AUTHORSHIP-CORRECTION.md).

Мета — побудувати нативну систему реалізації SENS на Free Pascal/Lazarus за класом компонентів подібну до SBCL: виконання, REPL, завантаження Core4, компіляція, діагностика, керування пам'яттю та образи. Це **не** реалізація Common Lisp.

## Архітектура: одна система, один інтерфейс

Кінцева форма WSM/SENS — єдина нативна інтерактивна система, побудована Free Pascal/Lazarus. Її ядро та користувацький інтерфейс є частинами одного продукту й одного робочого простору: редактор, навігація, фізичний перегляд `.sens`, виконання, компіляція та діагностика мають бути доступні через узгоджений UI. Ми не будуємо окремий headless-продукт, до якого GUI додається лише як тонкий фасад.

Усі нові користувацькі програми — інтерфейсні Lazarus/LCL-застосунки. CLI/TUI можуть бути внутрішніми засобами тестування, збірки та автоматизації, але не самостійними користувацькими продуктами й не основним способом роботи з програмами.

Внутрішні Pascal units залишаються спільними механізмами для IDE-команд і вікон; віджети не дублюють evaluator або мовні закони. Канонічне джерело семантики — pinned SENS Contract 12.0, як і раніше.

Bootstrap, production build і self-build мають спиратися на Free Pascal/Lazarus. Python не може бути обов'язковою залежністю виробничого ланцюга, runtime або генератором системи. Shell-скрипти допускаються як допоміжна оркестрація FPC та тестів.

## Мовний авторитет

Мовні закони визначає тільки pinned [репозиторій SENS](external/sens) (gitlink `15f49791ee6b84021e07101ec0629f9ecf324308`, Contract 12.0). Канонічна машинна мова — точні двійкові слова з доменом, шириною, бітами та ратифікованим законом. `.sens` несе фізичні паковані слова; українська `ук` і текстові `.lisp` є людськими проєкціями. Назва або текстова проєкція не створює семантики й не замінює двійковий свідок.

Contract 12.0 забороняє активні SID8/Sens8/Function8 маршрути. Наявність історичних файлів не означає, що їх дозволено включати до нового виконання; технічну міграцію не оголошено завершеною.

## Стан Core1 і REPL · 24.12.2026

Звірено з `main@47fe2147`, перелік перевірок — з `main@681ef0de`. Пін SENS: `15f49791` (Contract 12.0, `main` `sens` на 24.12 09:00; з попереднім піном `ea2fa0e9` закріплені файли різняться лише довідником guard).

**REPL** (`src/senscore1repl.lpr`) приймає 133 із 153 визначень pinned `core1.sens`. Відповіді нижче зібрано локально (Windows) і порівняно з оракулом `sens` 0.42.3.

| Вираз | REPL | Оракул | Стан |
|---|---|---|---|
| `(додати 2 3)` | `5` | `5` | збігається |
| `(перше …)`, `(третє …)`, `(четверте …)` на списках чисел | число | число | збігається |
| `(сполучити 5 (як-є (6 7)))` | `(5 6 7)` | `(5 6 7)` | збігається |
| `(сполучити 1 2)` | `(1 11 2)` | `(1 . 2)` | крапкова пара друкується як `11` |
| `(решта (як-є (2 . 3)))` | `((.) 3)` | `3` | розбіжність |
| `(як-є (2 (3 4)))` | `(2(3 4))` | `(2 (3 4))` | бракує пробілу |
| `(порожній? (як-є ()))`, `(тотожне? 2 2)` | `1` | `так` | інше подання логічної відповіді |
| `(частка 7 2)` | `3` | `7/2` | розбіжність, причину не досліджено |
| `(п'ятий (як-є (2 3 4 5 6)))`, `(атом? (як-є (2 3)))` | відмова | `6`, `ні` | читач механізму бере слова лише до 9 біт, числа мають 24 |
| `(довжина (як-є (2 3 4)))` | відмова | `3` | невідома координата тіла Core1 |
| `(як-є (a b))` | відмова | `фи` | літерні імена в даних проєкція не читає |

**Червоні перевірки.** Серед 257 workflow з прогонами на `main` останній прогін червоний у 20 (24.12 після перенесення піна, `main@681ef0de`).

| Перевірка | Причина |
|---|---|
| покриття фізичних визначень; фізичний admission | у `core1.sens` є слова по 12 біт, а читач цих інструментів їх не приймає |
| фізичний селектор | тест написано під старий `core1` (96 визначень, «третє» через D5:10011) |
| Core1 «частка» | чекає 129 визначень замість 153 і `DEFINE` D5:10111, якого в такому вигляді вже немає |
| чотири WideIR профілі; відтворюваність WideIR у різних середовищах | тест чекає 11 байтів перевірки запису від обгортки, а генератори вже перевіряють запис самі |
| паспорт інструкцій ELF64 | машинний шаблон не розпізнано; ймовірно те саме, не доведено |
| `wasi-target-probe` | на виконавці GitHub немає `wasmtime` |
| D6-кроки спільного WideIR | ручний запуск не перевіряється: політика вимагає pull request |
| відмова від внутрішнього замикання | обчислювач видав внутрішнє значення як успішний результат; **треба дослідити** |
| трійка AOT | пошкоджений T5M не дав коду відмови в сеансі; **треба дослідити** |
| захоплені середовища та GC; G6.188; машинні байти; три вікна Lazarus (D3, D1, умова) | причину не встановлено |
| захист енергоощадного CI | `human-authorship-guard.yml` запускається на push, а правило дозволяє це лише `core1-repl.yml` |
| динамічні D6 парне і непарне; фізичний D6 квадрат | причину не встановлено; були червоні й на pull request у жовтні |

Живий стан показує вкладка Actions.
Перезапуски за розкладом не викликають оракула, тому зелений запуск за розкладом не доводить збігу з оракулом: для цього потрібен ручний запуск або pull request.


## Що вже фізично реалізовано

Це історичний доказовий зріз, звірений із `main@448c2b7315cb7ea54fa7f48ddd82ce6b83e31e5a` станом на 30.10.2026. Він не є актуальним повним census поточного `main`: пізніші реалізації й зміни задач треба додавати лише разом із точними SHA, CI-свідками та межами доказу. Таблиця описує перевірені механізми, а не повну реалізацію мови.

| Частина | Доказ у репозиторії | Межа доказу |
|---|---|---|
| FPC headless build і CI | [`scripts/test.sh`](scripts/test.sh), [fpc-headless workflow](.github/workflows/fpc-headless.yml) | Збірка й механічні тести, не загальний семантичний паритет. |
| T5M фізичні байти та CLI | [`src/wsm.t5m.pas`](src/wsm.t5m.pas), [`src/wsm.t5madmission.pas`](src/wsm.t5madmission.pas), [`src/senst5m.lpr`](src/senst5m.lpr), [`scripts/test-t5m-cli.sh`](scripts/test-t5m-cli.sh), [`scripts/test-t5madmission.sh`](scripts/test-t5madmission.sh) | Обмежений потоковий допуск, транспорт, читабельний перегляд і D2-структурна перевірка; не саме виконання. |
| D2 AST та фізичні позиції | [`src/wsm.d2source.pas`](src/wsm.d2source.pas), [`src/wsm.physloc.pas`](src/wsm.physloc.pas), [`scripts/test-d2source.sh`](scripts/test-d2source.sh), [`scripts/test-physloc.sh`](scripts/test-physloc.sh) | Структура й точні фізичні інтервали слова/байта/трита, не семантичне тлумачення. |
| Доменні координати | [`src/wsm.domain.pas`](src/wsm.domain.pas), [`src/wsm.bind.pas`](src/wsm.bind.pas), [`src/wsm.binarybind.pas`](src/wsm.binarybind.pas), [`src/wsm.binarylocbind.pas`](src/wsm.binarylocbind.pas), [`src/wsm.binarytree.pas`](src/wsm.binarytree.pas), [`src/sensbinary.lpr`](src/sensbinary.lpr) | Exact-domain зіставлення, фізичне дерево AST та CLI-огляд; сама координата не доводить викличність. |
| Виконання D3 | [`src/wsm.nativeeval.pas`](src/wsm.nativeeval.pas), [`src/wsm.binaryexec.pas`](src/wsm.binaryexec.pas), [`src/sensvykon.lpr`](src/sensvykon.lpr), [`scripts/test-binaryexec.sh`](scripts/test-binaryexec.sh), [фізичні T5M-свідки](evidence/nativeeval-g3-2/README.uk.md) | Вузькі точні D1/D3-форми фізичного `.sens` проходять T5M/D2 до наявного evaluator. Це не загальне виконання програм і не загальний `.sens`↔`.lisp` перетворювач. |
| Явний CLI української проєкції | [`src/sens_uk_d3.lpr`](src/sens_uk_d3.lpr), [`scripts/test-sens-uk-d3.sh`](scripts/test-sens-uk-d3.sh), [ізольований FPC workflow](.github/workflows/native-uk-d3-cli.yml) | Окремий режим виконує вузькі D3-форми з явно заданої `ук`-проєкції; це не oracle і не приймач фізичного `.sens`. |
| Середовище й сесійні механізми | [`src/wsm.envframe.pas`](src/wsm.envframe.pas), [`src/wsm.session.pas`](src/wsm.session.pas), [`src/wsm.sessiond3.pas`](src/wsm.sessiond3.pas), [`src/wsm.lineinput.pas`](src/wsm.lineinput.pas), [`src/wsm.sessionwire.pas`](src/wsm.sessionwire.pas) | Є виконання підтриманих D3-форм у багатоформовій сесії; фрейми, багаторядковий ввід і приватний пакетний транспорт мають власні межі. Це ще не повний SENS REPL. |
| Core4 джерело й перше виконання | [`src/wsm.core4source.pas`](src/wsm.core4source.pas), [`src/wsm.core4slice.pas`](src/wsm.core4slice.pas), [`src/wsm.core4runtime.pas`](src/wsm.core4runtime.pas), [перевірка виконання](scripts/test-core4runtime.sh), [FPC workflow](.github/workflows/core4-runtime.yml) | Loader бере перші три визначення з canonical pinned `core4.sens`: D4 DEFINE/LAMBDA замикання і два точні D24-атоми. Ім’я/параметр зв’язуються за exact D7-послідовністю; повторні виклики повертають незмінний атомний аргумент, а глобальні імена — завантажене exact-значення. Числової арифметики цей зріз не виконує. Це не загальний evaluator Core4, не довільні тіла/структури та не виконання `.lisp` як канонічного джерела. |
| Виконання та вибіркова AOT-компіляція Core1 | [`src/wsm.core1selektor.pas`](src/wsm.core1selektor.pas), [`src/senscore1selektor.lpr`](src/senscore1selektor.lpr), [census допуску](scripts/test-core1-census.sh), [статична поверхня Core1](knowledge/core1-poverhnia.md), [три фізичні Core1 визначення у ELF64](scripts/test-core1trio.sh), [AOT додавання](scripts/test-lowerpinnedcore1add.sh), [AOT множення](scripts/test-lowerpinnedcore1mul.sh) | Відбірник приймає **133 із 153** фізичних визначень pinned `core1.sens`; окремо додавання, віднімання й множення проходять із фізичних Core1 визначень до трьох ELF64; перевірено 4 пари D12 аргументів (12 незалежних pinned SENS REPL oracle результатів у workflow). Статичний підрахунок української проєкції `core1.lisp` показує, що на попередньому піні (2c498b35) всі 129 визначень потребували `функція` або `мітка`; це інвентар проєкції, не доказ бінарного admission чи виконання. Існують конкретні виконувані приклади для селекторів D3/D4/D5/D6, рекурсії, арифметики та інших форм. | Відхилені 20 із 153 визначень; admission не доводить виконання всіх 133 тіл. Немає повного Core1, GC-інтеграції чи загального компілювання бібліотеки. |
| Проміжні подання та нативна AOT-компіляція | [`src/wsm.compiler.pas`](src/wsm.compiler.pas), [`src/wsm.exactir.pas`](src/wsm.exactir.pas), спільний [`src/wsm.wideir.pas`](src/wsm.wideir.pas), [`src/senschyslo.lpr`](src/senschyslo.lpr), [фізичний D5→WideIR→ELF тест](scripts/test-irwidefront-chastka.sh), [D6 кроки спільного WideIR](scripts/test-irwidefront-d6-kroky.sh), [потоковий T5M→WideIR→ELF CLI](src/senswidepotikelf.lpr), [16 потокових ELF і незалежний SENS oracle](scripts/test-widepotikelf.sh), [відтворюваність 32 ELF у різних середовищах](scripts/test-wideir-repro-context.sh), [відтворюваність 22 програм при FPC O1/O2](scripts/test-wideelf-vidtvoriuvanist.sh), [механічне підтвердження виконання трьох ELF](scripts/test-native-elf-evidence.sh), [відтворюваність файлового AOT Core1](scripts/test-bodyfile-vidtvoriuvanist.sh), [вкладені D5 дерева](scripts/test-wide-atom-nested.sh), [AOT тіла з фізичного `.sens`](src/sensbodyfileelf.lpr), [D1/D24 умови й взаємна рекурсія](scripts/test-lowerd24.sh), [повний D24 у фізичному T5M stdout](scripts/test-bodyt5mstdout.sh), [незалежний SENS-допуск](scripts/sens-oracle-first-elf.sh), [профільні CI](.github/workflows/ir-wide-front-d6-kroky.yml) | Перевірено фізичні шляхи до ELF64: 107 вкладених D5 програм; 16 атомарно опублікованих вкладених D5 ELF; 20 змішаних D5/D6 кроків і 20/20 збігів із pinned SENS 12.0; 16 програм через фізичний T5M stdin→спільний WideIR→ELF stdout із 16/16 машинними та незалежними SENS результатами й 20 негативами; 22 фізичні D5 програми, кожна зібрана окремими FPC `-O1` і `-O2`, із 22/22 побайтково однаковими ELF та 44 машинними виконаннями; окремий механічний доказ точного запуску трьох ELF проти фізичних очікуваних байтів (без незалежного семантичного оракула). Також перевірено відтворення 32 ELF запусків у змінених середовищах і 18 фізичних Core1 AOT запусків у двох збірках. Body AOT повертає повний D24 як п’ятибайтовий фізичний T5M stdout у дев’яти вузьких випадках: чотири результати звірені з незалежним SENS REPL, ще три рекурсивні випадки мають явно позначений прямий оракул. `wsm.lowerd24` тепер має `LowerPairELF`: п’ять взаємно-рекурсивних `парне/непарне` викликів виконуються в одному ELF; очікування позначені як прямий математичний оракул, не незалежний SENS REPL. LOWER24 suite має 131 перевірку. | Це кілька реальних, але профільних шляхів, не загальний компілятор. Потоковий CLI приймає фізичний T5M і віддає ELF для допущених профілів, але не реалізує довільний runtime ABI. `SIR1` та `ExactIR` самі не є виконуваними backend-ами; повний Core1/Core4, загальний оптимізатор і довільні програми не компілюються. Для body AOT D24 аргументи задані на етапі компіляції, не через runtime ABI; взаємна рекурсія перевірена лише у вузькому парному API. `native-elf-evidence` підтверджує байти трьох запусків, але прямо фіксує `oracle=NOT-CHECKED`; ці перевірки не вимірюють енергію. |
| Змішані фізичні дерева D5 | [`src/sensarithderevoelf.lpr`](src/sensarithderevoelf.lpr), [`src/wsm.irarithderevo.pas`](src/wsm.irarithderevo.pas), [перевірка](scripts/test-irarithderevo.sh), [FPC/SENS workflow](.github/workflows/ir-arithderevo.yml) | Canonical T5M проходить pinned WideIR і exact D5:01010/01011 binding; кожен проміжний результат перевіряється як D12, а непідтримана D24 promotion відхиляється. Існує машинне збереження лівого піддерева через `PUSH/POP` та перевірений порядок `ADD/SUB`. | 32 різні дерева з 1–31 операцією → 32 ELF64 PIE, 32/32 фізичних T5M результатів підтверджені pinned SENS 12.0; перевірено 17+2 негативи. Межа: лише ці два D5 закони й дерева до 31 операції; немає загального компілятора або енергетичного виміру. |
| Lazarus IDE | [Пакунок `ide/sens_ide_map.lpk`](ide/sens_ide_map.lpk), [українська інструкція](ide/README.uk.md), [GTK2/Xvfb gate](scripts/test-sens-ide-compile.sh), [архівний YAML опис workflow](staged-out/workflows/lazarus-sens-ide-compiler.yml) | IDE-пакунок має команди мапи та компіляції фізичного `.sens` через спільний WideIR; форма може виконати лише щойно перевірений ELF64 і показати точні T5M байти/біти. Раніше GTK2/Xvfb gate збирав design-time IDEIntf/LCL, але його workflow тепер збережено поза активним `.github/workflows`. | Цей історичний автоматизований тест не доводить ручну інсталяцію пакунка в повну Lazarus IDE. Це не GUI-runtime і не дозвіл запускати довільний ELF чи довільну SENS-програму. |
| Енергетичні виміри | [RAPL-порівняння 16 готових ELF](evidence/energy-four-elf-20261029/README.uk.md), [D24 native-loop матриця](evidence/energy-native-d12-loop-20261029/README.uk.md), [порівняння Core1/SENS REPL](docs/energy-repl-core1.uk.md), [Fibonacci-протокол](benchmarks/cross-language/fib/energy-cross.uk.md), [Ackermann parity без рейтингу часу](benchmarks/cross-language/ackermann/README.uk.md), [машинна математика SSE2/AVX2](benchmarks/energy-machine-math-20261030/README.uk.md) | Є реальні локальні RAPL спостереження для конкретних готових ELF і вузьких ядер; окремі протоколи перевіряють той самий результат, сирі пакетні лічильники й відтворюваність. | Це не енергія окремого процесу і не рейтинг мов. Нові D5/D6, потоковий AOT, відтворюваність ELF і Ackermann перевіряють коректність/відтворення, не час чи джоулі. Старі чотири D3 форми, одна D24-сума, REPL-форма та SSE2/AVX2 dot-product не доводять загальну енергоефективність SENS. Hosted CI не вимірює фізичні джоулі. |
| Перевірка модулів WASI | [ланцюг доказу](docs/wasi-evidence-chain.md), [перевіряч імпортів](scripts/wasi-check-imports.lpr), [запис виконання](evidence/wasi-chain/witness-ok.json) | Модуль-свідок запускається; сам Free Pascal модулів WASI ще не збирає: [бракує крос-компілятора](evidence/wasi-target-probe/verdict.env) |
| GC, діагностика та знімок фрейму | [`src/wsm.gc.pas`](src/wsm.gc.pas), [`src/wsm.debugtrace.pas`](src/wsm.debugtrace.pas), [`src/wsm.faulttrace.pas`](src/wsm.faulttrace.pas), [`src/wsm.uktrace.pas`](src/wsm.uktrace.pas), [`src/wsm.image.pas`](src/wsm.image.pas), [`scripts/test-uktrace.pas`](scripts/test-uktrace.pas) | Є українська проєкція точних кадрів і знімка помилки; це перевірені механізми, не інтегрований runtime GC і не повний образ системи. |

Загальний стан, відкриті залежності та незавершені вертикалі ведуться в [дорожній карті](docs/native-system-roadmap.uk.md) та задачах [#41](https://github.com/juv4uk/wsm-lazarus/issues/41) — [#48](https://github.com/juv4uk/wsm-lazarus/issues/48). Є вузькі фізичний `.sens`/T5M та український `ук` входи. Нативний backend уже породжує ELF64 для перевірених профілів, але не компілює довільну SENS-програму. Перший Core4 binary slice доводить лише конкретне одноаргументне замикання та атомні глобали. Повний Core4, повний REPL і загальний семантичний паритет не доведені.

## Мінімальні перевірки

Потрібен Free Pascal trunk **3.3.1**, закріплений у [`refs/fpc-toolchain.properties`](refs/fpc-toolchain.properties) (точний коміт `FPC_SOURCE_COMMIT`; CI збирає його через `scripts/fpc-restore.sh`), і матеріалізований pinned authority slice. Локально той самий коміт ставить fpcupdeluxe (`C:\fpcupdeluxe`). Lazarus IDE-вертикаль у CI поки лишається на apt FPC 3.2.2 / Lazarus 3.0 — її міграція окрема:

```sh
./scripts/sync-authority.sh
./scripts/test.sh
```

Окремо зібрати та перевірити інструмент структурного допуску pinned Core4:

```sh
./scripts/test-core4-cli.sh
./build/m0.2/bin/senscore4 --check .
```

Вузький реальний виклик першого визначення з canonical Core4 `.sens`:

```sh
./scripts/test-core4runtime.sh
```

Тест доводить завантаження трьох початкових pinned визначень: першого
D4 DEFINE/LAMBDA і двох D24-атомів; exact D7-зв'язування; два послідовні
виклики замикання з D1/D24 та читання обох D24-глобалів. D24 значення
переносяться непрозоро — це не арифметика. Це не означає, що всі Core4-форми
або REPL підтримуються.

`.sir` — внутрішній структурний формат. Він не є канонічним `.sens`, виконуваною програмою або доказом семантичної відповідності.

## Принцип

**SENS задає закони; Free Pascal/Lazarus реалізує механізми.** Нові людські поняття, задачі, коміти, пояснення й документацію формулюй українською. Дивись [правила агентів](AGENTS.md) та [архітектурну дорожню карту](docs/native-system-roadmap.uk.md).

## Ліцензія та походження

**Авторство.** Авторська робота в цьому репозиторії є виключно роботою AHAPXICT. Автор не дозволяє применшувати його внесок у розвиток наук і технологій або приписувати його роботу машині чи іншій людині.

**Authorship.** The authored work in this repository is solely the work of AHAPXICT. The author does not permit belittling this contribution to science and technology, or attributing the work to a machine or to another person.

**Авторська робота власника — під ВОЛЬНОСТЯМИ. Чужі роботи — під ліцензіями їхніх правовласників. Не знаєш, чий твір, — запитай власника.**

Код, документація, конфігурації та інші авторські матеріали WSM Lazarus — робота AHAPXICT під [ВОЛЬНОСТЯМИ](LICENSE). Upstream-компоненти, Free Pascal/Lazarus, SDK, бібліотеки, запозичений код, дані та інші сторонні матеріали зберігають власні LICENSE, copyright, attribution і NOTICE. Кореневий LICENSE не перелiцензовує автоматично все дерево.

Встановлюй конкретні факти про автора, джерело, точний scope і чинні умови матеріалу. Категорій авторства чи походження не запроваджуй: власник їх не дозволяв. GitHub owner, назва репозиторію, локальний commit, fork/import або присутність файла в дереві не доводять авторства чи права на перелiцензування. Зовнішній контриб'ютор має явно надати необхідні ліцензійні умови та підтвердити право їх надати. Якщо програмний інструмент приніс чужий матеріал, збережи його автора, джерело й умови.

Переваги задуму ВОЛЬНОСТЕЙ: короткий людяний текст; легке ознайомлення; свобода користування, вивчення, зміни й творення нового; взаємність волі; відмова від панування над наступником; повага до наступних творців; прагнення залишати більше можливостей і менше залежності; симетрія автора й отримувача; технологічна нейтральність. Усе сказано в самому LICENSE.

Усе сказано в самому LICENSE; не приписуй йому положень, яких у ньому немає. Не називай ВОЛЬНОСТІ MIT/GPL/Apache-compatible, copyleft, permissive, public domain, OSI-approved або SPDX-listed. `LicenseRef-VOLNOSTI` — ідентифікатор ВОЛЬНОСТЕЙ: так стандарт SPDX позначає ліцензії поза своїм переліком.

Канонічний текст — п'ять речень у [LICENSE](LICENSE); не змінювати його без прямого рішення власника. PACTA — етичне пояснення, не додаткова ліцензія; VEPL/HFL та інші нератифіковані чернетки не є чинними умовами.

Повна міжрепозиторна політика та алгоритм агентів: [LICENSING-POLICY.md](https://github.com/juv4uk/pravda/blob/master/docs/LICENSING-POLICY.md).


## Межа внутрішніх інструментів

Наявні `sensbinary`, `sensvykon`, `sens_uk_d3` та інші CLI-команди — перевірені технічні інструменти й механічні свідки. Їхня наявність не встановлює продуктову вимогу створювати нові консольні програми. Нові користувацькі робочі процеси інтегруються до єдиного Lazarus/LCL інтерфейсу.

Історичні машинні записи авторства та співавторства в Git зафіксовані в [реєстрі корекцій атрибуції](https://github.com/juv4uk/pravda/blob/master/docs/AUTHORSHIP-CORRECTIONS-2026-12-23.md); ці записи не визнаються людським авторством.
