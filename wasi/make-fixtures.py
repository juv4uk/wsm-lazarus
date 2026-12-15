# SPDX-License-Identifier: LicenseRef-VOLNOSTI
"""Згенерувати WASI-модулі-фікстури байтами, без компілятора.

Навіщо: у екосистемі досі **немає жодного справжнього WASI-модуля**, який можна
подати перевірячу або запустити. FPC не дає WASI на закріпленій версії
(`ppcrosswasm32` відсутній), `cml` генерує свої модулі у своєму CI, а `sens` — у
своєму. Тому профіль і перевірка імпортів не мали на чому перевірити себе
наскрізь.

Ці фікстури закривають саме цю прогалину: маленькі модулі, згенеровані тут
байтами, з відомим наперед виводом. Вони не претендують бути продуктом FPC чи
CML — вони інструмент перевірки, і так і названі.

  witness-ok.wasm     відповідає рівню witness: fd_write + proc_exit, друкує
                      рівно `WASI-WITNESS|ok` у stdout і виходить з 0;
  witness-refused.wasm  той самий модуль, але з імпортом `path_open` — перевірка
                      мусить його відхилити, хоч він і запускається.

Другий модуль існує, щоб довести різницю: **модуль, що запускається, не
обов'язково відповідає профілю**. Саме цю різницю `cml-wasm-imports` не ловить.
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parent / "fixtures"
MESSAGE = b"WASI-WITNESS|ok\n"
MESSAGE_ADDR = 16
IOVEC_ADDR = 0
NWRITTEN_ADDR = 8


def uleb(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if value:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def sleb(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value & 0x7F
        value >>= 7
        if (value == 0 and not byte & 0x40) or (value == -1 and byte & 0x40):
            out.append(byte)
            return bytes(out)
        out.append(byte | 0x80)


def name(text: str) -> bytes:
    raw = text.encode()
    return uleb(len(raw)) + raw


def section(section_id: int, payload: bytes) -> bytes:
    return bytes([section_id]) + uleb(len(payload)) + payload


def build(extra_imports: tuple[str, ...] = ()) -> bytes:
    """Мінімальний модуль: fd_write(fd=1, iov, 1, nwritten), proc_exit(0)."""
    # Типи: 0 = (i32,i32,i32,i32)->i32 (fd_write), 1 = (i32)->() (proc_exit),
    #        2 = ()->() (_start), 3 = path_open, 4 = path_filestat_get.
    #
    # Справжні підписи, а не «той самий, що fd_write». Це важливо: рушій звіряє
    # тип кожного імпорту при інстанціюванні, і модуль із неправильним підписом
    # не запускається взагалі — тобто фікстура, яка мала показати «запускається,
    # але профіль відхиляє», не показала нічого, поки її не виконали під рушієм.
    types = (
        uleb(5)
        + b"\x60" + uleb(4) + b"\x7f\x7f\x7f\x7f" + uleb(1) + b"\x7f"
        + b"\x60" + uleb(1) + b"\x7f" + uleb(0)
        + b"\x60" + uleb(0) + uleb(0)
        # path_open(dirfd, dirflags, path, path_len, oflags, rights_base,
        #           rights_inheriting, fdflags, opened_fd) -> errno
        + b"\x60" + uleb(9) + b"\x7f\x7f\x7f\x7f\x7f\x7e\x7e\x7f\x7f" + uleb(1) + b"\x7f"
        # path_filestat_get(fd, flags, path, path_len, buf) -> errno
        + b"\x60" + uleb(5) + b"\x7f\x7f\x7f\x7f\x7f" + uleb(1) + b"\x7f"
    )

    entries = [
        ("wasi_snapshot_preview1", "fd_write", 0),
        ("wasi_snapshot_preview1", "proc_exit", 1),
    ]
    # Справжні підписи тих імпортів, які фікстури оголошують додатково.
    # Інакше рушій відхиляє модуль на інстанціюванні, і фікстура доводить лише
    # те, що перевірка імпортів читає імена — а це й так видно з коду.
    signatures = {
        "path_open": 3,
        "path_filestat_get": 4,
    }
    for extra in extra_imports:
        entries.append(("wasi_snapshot_preview1", extra, signatures.get(extra, 0)))

    imports = uleb(len(entries))
    for module_name, field_name, type_index in entries:
        imports += name(module_name) + name(field_name) + b"\x00" + uleb(type_index)

    # Одна функція типу 2.
    functions = uleb(1) + uleb(2)

    # Одна сторінка пам'яті.
    memory = uleb(1) + b"\x00" + uleb(1)

    exports = uleb(2) + name("memory") + b"\x02" + uleb(0) + name("_start") + b"\x00" + uleb(
        len(entries)
    )

    body = bytearray()
    # Лічильник оголошень локальних змінних. Без цього байта рушій читає перший
    # opcode (0x41) як кількість локальних змінних і відхиляє модуль на
    # валідації: «local decls count bigger than remaining function size».
    body += b"\x00"
    body += b"\x41" + sleb(1)          # i32.const 1   (stdout)
    body += b"\x41" + sleb(IOVEC_ADDR)  # i32.const 0   (iovs)
    body += b"\x41" + sleb(1)          # i32.const 1   (iovs_len)
    body += b"\x41" + sleb(NWRITTEN_ADDR)  # i32.const 8 (nwritten)
    body += b"\x10" + uleb(0)          # call fd_write
    body += b"\x1a"                    # drop
    body += b"\x41" + sleb(0)          # i32.const 0
    body += b"\x10" + uleb(1)          # call proc_exit
    body += b"\x0b"                    # end
    code = uleb(1) + uleb(len(body)) + bytes(body)

    # Дані: iovec {ptr=16, len=len(MESSAGE)} за адресою 0, рядок за адресою 16.
    data_payload = (
        struct.pack("<II", MESSAGE_ADDR, len(MESSAGE))
        # Порожнеча до MESSAGE_ADDR: iovec займає 8 байт, а рядок мусить лежати
        # саме за адресою, на яку вказує iovec, інакше fd_write читає нулі.
        + b"\x00" * (MESSAGE_ADDR - 8)
        + MESSAGE
    )
    data = uleb(1) + b"\x00" + b"\x41" + sleb(IOVEC_ADDR) + b"\x0b" + uleb(
        len(data_payload)
    ) + data_payload

    return (
        b"\x00asm"
        + struct.pack("<I", 1)
        + section(1, types)
        + section(2, imports)
        + section(3, functions)
        + section(5, memory)
        + section(7, exports)
        + section(10, code)
        + section(11, data)
    )


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    fixtures = {
        "witness-ok.wasm": build(),
        "witness-refused.wasm": build(extra_imports=("path_open",)),
        # Модуль форми collector: оголошує доступ до попередньо відкритого дерева.
        # Він структурний, а не виконуваний: перевіряє, що рівень collector
        # приймає саме той набір, який для нього описали, і що рівень witness
        # його відхиляє. Виконання такого модуля ніхто не бачив — і фікстура
        # цього не заявляє.
        "collector-ok.wasm": build(
            extra_imports=(
                "path_open",
                "fd_prestat_get",
                "fd_prestat_dir_name",
                "path_filestat_get",
                "fd_close",
            )
        ),
    }
    for filename, data in fixtures.items():
        path = OUT / filename
        path.write_bytes(data)
        print(f"{path.relative_to(OUT.parent.parent)}  {len(data)} байт")
    return 0


if __name__ == "__main__":
    sys.exit(main())
