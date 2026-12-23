# Виправлення атрибуції авторства / Authorship attribution correction

**Дата фіксації:** 23 грудня 2026 року  
**Власник і автор власної роботи:** [AHAPXICT](https://github.com/juv4uk)  
**Git identity власника:** `juv4uk`

## Декларація власника

Власник цього репозиторію заявляє: програмний інструмент, модель або інша машина не є суб'єктом авторства чи співавторства. Їхні назви не визнаються авторами, співавторами або правовласниками його роботи. Інструменти є засобами, якими користується людина.

Для власної роботи в цьому репозиторії авторська атрибуція належить власнику — **AHAPXICT**. Git-коміти від імені власника мають використовувати Git identity **juv4uk**. Автоматизований інструмент не повинен додаватися до Git author, committer або `Co-authored-by`.

Ця декларація не привласнює сторонні людські внески: справжнє авторство інших людей, upstream provenance, ліцензії та NOTICE для сторонніх матеріалів мають залишатися точними.

## Виявлені помилкові історичні записи

Під час аудиту Git-історії цього репозиторію виявлено:

- `Co-authored-by: Claude`: **79** комітів.
- `Co-authored-by: Kriya`: **0** комітів.
- Коміти з машинною author/committer identity: **18**.
- Ідентичності в останній категорії: 17 × `wsm-lazarus agent`, 1 × `SENS agent`.

Ці підписи є історичними текстовими та метаданими Git, а не підтвердженням суб'єктності інструмента, реального людського внеску чи надання йому авторських прав. Власник не визнає такі машинні записи співавторством.

## Статус

Цей документ є публічним виправленням трактування історичних записів. Він **не приховує**, що старі об'єкти Git усе ще містять ці поля або рядки. Фактичне переписування історії не виконане.

Нове правило автоматичної перевірки розміщене в `.github/workflows/human-authorship-guard.yml`. Воно перевіряє нові коміти у pull request і під час оновлення основних гілок.

Історичні записи можуть бути фізично вилучені лише контрольованим переписуванням усього ураженого графа комітів і залежних refs. Воно має зберегти дерева файлів, parent relationships, дати, справжні людські авторства, теги та працездатність відкритих PR. Не можна підміняти історію squash-комітом або видавати новий коміт за старий.

---

## English

The owner declares that a software tool, model, or machine is not an author or co-author. Tools are instruments used by a human; their names are not recognized as authors, co-authors, or rights holders of the owner's work.

The owner's own work in this repository is attributed to **AHAPXICT**. Git commits made on the owner's behalf use the owner's Git identity, **juv4uk**. Genuine human contributions and third-party upstream provenance must remain accurately attributed.

The audit found 79 Claude co-author trailers, 0 Kriya co-author trailers, and 18 commits with machine author/committer identities in this repository. These are erroneous machine attributions and are not recognized as human authorship or co-authorship.

This notice corrects their public interpretation; it does not claim that immutable historical Git objects have already been rewritten. A complete rewrite remains outstanding and must preserve the commit graph, timestamps, genuine human attribution, tags, and open pull requests.
