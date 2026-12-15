# SPDX-License-Identifier: LicenseRef-VOLNOSTI
"""Перевірити імпорти WASI-модуля проти спільного профілю — з бінарника.

Навіщо це існує: аудит екосистеми показав, що **ніде** профіль імпортів не
застосовується до чужого модуля. У `cml` бюджет імпортів — це assert над власним
артефактом у тесті; утиліта `cml-wasm-imports` allowlist не має і виходить з 0 на
модулі з дев'ятьма імпортами. Профіль без точки застосування — це документ, а не
контракт.

Що перевіряється, у цьому порядку:

  1. магія й версія: `\\0asm` + 1. Компонент (версія 0x0d) відхиляється, бо це не
     ядровий модуль;
  2. секція імпортів (id 2): кожен `(module, name, kind)` мусить мати
     `module == wasi_snapshot_preview1`, `kind == function` і `name` у дозволеному
     наборі рівня. Простір імен `env`, `wsm` чи вендорний — відмова, хоч би як
     звався імпорт;
  3. секція старту (id 8) мусить бути відсутня;
  4. експорти мусять містити `memory` і `_start`.

Коди виходу:
  0 — модуль відповідає рівню;
  1 — не відповідає; у stderr перше порушення з його (module, name);
  2 — файл не читається або не є wasm-модулем;
  64 — погане використання.

Межа: перевіряється **оголошення** імпортів, не поведінка. Модуль може відповідати
профілю і все одно брехати у виводі — це робота свідка й oracle, не цього скрипта.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_PROFILE = ROOT / "wasi" / "wasi-profile.snapshot.json"

WASM_MAGIC = b"\x00asm"
CORE_VERSION = 1
COMPONENT_VERSION = 0x0D
SECTION_IMPORT = 2
SECTION_START = 8
SECTION_EXPORT = 7
KIND_FUNCTION = 0
KIND_NAMES = {0: "function", 1: "table", 2: "memory", 3: "global", 4: "tag"}


class NotWasm(Exception):
    """The bytes are not a core WebAssembly module."""


def read_uleb(data: bytes, offset: int) -> tuple[int, int]:
    """LEB128 без знаку. Повертає (значення, нова позиція)."""
    result = 0
    shift = 0
    while True:
        if offset >= len(data):
            raise NotWasm("обірваний LEB128")
        byte = data[offset]
        offset += 1
        result |= (byte & 0x7F) << shift
        if not byte & 0x80:
            return result, offset
        shift += 7
        if shift > 35:
            raise NotWasm("LEB128 завдовжки понад 5 байт")


def read_name(data: bytes, offset: int) -> tuple[str, int]:
    length, offset = read_uleb(data, offset)
    end = offset + length
    if end > len(data):
        raise NotWasm("обір'яне ім'я")
    return data[offset:end].decode("utf-8", "replace"), end


def sections(data: bytes) -> dict[int, bytes]:
    """Розкласти модуль на секції: id -> вміст. Дублікат id — помилка формату."""
    if len(data) < 8 or data[:4] != WASM_MAGIC:
        raise NotWasm("немає магії \\0asm")
    version = int.from_bytes(data[4:8], "little")
    if version == COMPONENT_VERSION:
        raise NotWasm("це Component Model-компонент, а не ядровий модуль")
    if version != CORE_VERSION:
        raise NotWasm(f"неочікувана версія модуля: {version}")

    found: dict[int, bytes] = {}
    offset = 8
    while offset < len(data):
        section_id = data[offset]
        offset += 1
        size, offset = read_uleb(data, offset)
        end = offset + size
        if end > len(data):
            raise NotWasm(f"секція {section_id} виходить за межі файла")
        if section_id in found:
            raise NotWasm(f"секція {section_id} повторюється")
        found[section_id] = data[offset:end]
        offset = end
    return found


def imports(data: bytes) -> list[tuple[str, str, int]]:
    """Список (module, name, kind) із секції імпортів."""
    found = sections(data)
    payload = found.get(SECTION_IMPORT)
    if payload is None:
        return []

    count, offset = read_uleb(payload, 0)
    result: list[tuple[str, str, int]] = []
    for _ in range(count):
        module, offset = read_name(payload, offset)
        name, offset = read_name(payload, offset)
        if offset >= len(payload):
            raise NotWasm("обір'яний опис імпорту")
        kind = payload[offset]
        offset += 1
        # Пропустити дескриптор, щоб дійти до наступного імпорту.
        if kind == KIND_FUNCTION:
            _, offset = read_uleb(payload, offset)
        elif kind == 1:  # table
            if offset >= len(payload):
                raise NotWasm("обір'яний table-дескриптор")
            offset += 1
            flags = payload[offset] if offset < len(payload) else 0
            offset += 1
            _, offset = read_uleb(payload, offset)
            if flags & 1:
                _, offset = read_uleb(payload, offset)
        elif kind == 2:  # memory
            flags = payload[offset] if offset < len(payload) else 0
            offset += 1
            _, offset = read_uleb(payload, offset)
            if flags & 1:
                _, offset = read_uleb(payload, offset)
        elif kind == 3:  # global
            if offset + 2 > len(payload):
                raise NotWasm("обір'яний global-дескриптор")
            offset += 2
        elif kind == 4:  # tag
            if offset >= len(payload):
                raise NotWasm("обір'яний tag-дескриптор")
            offset += 1
            _, offset = read_uleb(payload, offset)
        else:
            raise NotWasm(f"невідомий вид імпорту: {kind}")
        result.append((module, name, kind))
    return result


def exports(data: bytes) -> list[str]:
    found = sections(data)
    payload = found.get(SECTION_EXPORT)
    if payload is None:
        return []
    count, offset = read_uleb(payload, 0)
    names: list[str] = []
    for _ in range(count):
        name, offset = read_name(payload, offset)
        if offset >= len(payload):
            raise NotWasm("обір'яний опис експорту")
        offset += 1  # kind
        _, offset = read_uleb(payload, offset)
        names.append(name)
    return names


def check(data: bytes, profile: dict, tier: str) -> list[str]:
    """Порушення профілю в порядку оголошення. Порожній список — відповідає."""
    problems: list[str] = []
    found = sections(data)
    tiers = profile["tiers"]
    if tier not in tiers:
        raise KeyError(f"невідомий рівень: {tier}; є {sorted(tiers)}")
    allowed = set(tiers[tier]["allowed"])
    import_module = profile["import_module"]
    required_exports = profile["required_exports"]

    for module, name, kind in imports(data):
        if module != import_module:
            problems.append(
                f"імпорт із чужого простору імен: {module}.{name} "
                f"(дозволено лише {import_module})"
            )
            continue
        if kind != KIND_FUNCTION:
            problems.append(
                f"{module}.{name}: вид імпорту {KIND_NAMES.get(kind, kind)}, "
                "а профіль допускає лише function"
            )
            continue
        if name not in allowed:
            problems.append(
                f"{module}.{name}: імпорт не входить у рівень '{tier}' "
                f"(дозволено: {', '.join(sorted(allowed))})"
            )

    if SECTION_START in found:
        problems.append(
            "модуль має секцію старту; профіль вимагає, щоб _start викликав господар"
        )

    present = set(exports(data))
    for required in required_exports:
        if required not in present:
            problems.append(f"немає обов'язкового експорту '{required}'")

    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("module", type=Path, help="файл .wasm")
    parser.add_argument(
        "--profile", type=Path, default=DEFAULT_PROFILE, help="профіль (JSON)"
    )
    parser.add_argument("--tier", default="witness", help="рівень профілю")
    args = parser.parse_args(argv)

    if not args.module.is_file():
        print(f"немає такого модуля: {args.module}", file=sys.stderr)
        return 2
    if not args.profile.is_file():
        print(f"немає такого профілю: {args.profile}", file=sys.stderr)
        return 2

    profile = json.loads(args.profile.read_text(encoding="utf-8"))
    data = args.module.read_bytes()

    try:
        problems = check(data, profile, args.tier)
    except NotWasm as error:
        print(f"WASI-IMPORTS|not-a-core-module|{error}", file=sys.stderr)
        return 2

    if problems:
        print(f"WASI-IMPORTS|refused|tier={args.tier}", file=sys.stderr)
        for problem in problems:
            print(f"  {problem}", file=sys.stderr)
        return 1

    count = len(imports(data))
    print(f"WASI-IMPORTS|ok|tier={args.tier}|imports={count}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
