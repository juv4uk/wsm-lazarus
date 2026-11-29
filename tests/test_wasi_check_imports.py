# SPDX-License-Identifier: LicenseRef-Volnist
"""Перевірка імпортів мусить відмовляти — інакше вона нічого не варта.

Кожен тест будує wasm-модуль байтами вручну: компілятора в CI для цього не треба, а
синтетичний модуль дозволяє перевірити саме те, що треба, без залежності від того,
що згенерує fpc чи cml.
"""

from __future__ import annotations

import importlib.util
import json
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "wasi-check-imports.py"
PROFILE = ROOT / "wasi" / "wasi-profile.snapshot.json"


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


def name(text: str) -> bytes:
    raw = text.encode()
    return uleb(len(raw)) + raw


def module(imports: list[tuple[str, str]], exports: list[str] = ("memory", "_start"),
           start: bool = False, version: int = 1) -> bytes:
    body = uleb(len(imports))
    for mod, field in imports:
        body += name(mod) + name(field) + b"\x00" + uleb(0)
    out = b"\x00asm" + struct.pack("<I", version)
    if imports:
        out += b"\x02" + uleb(len(body)) + body

    exp = uleb(len(exports))
    for index, item in enumerate(exports):
        exp += name(item) + b"\x00" + uleb(index)
    out += b"\x07" + uleb(len(exp)) + exp

    if start:
        out += b"\x08" + uleb(1) + uleb(0)
    return out


class CheckImportTests(unittest.TestCase):
    def setUp(self) -> None:
        spec = importlib.util.spec_from_file_location("wasi_check", SCRIPT)
        self.module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(self.module)
        self.profile = json.loads(PROFILE.read_text(encoding="utf-8"))

    def problems(self, data: bytes, tier: str = "witness") -> list[str]:
        return self.module.check(data, self.profile, tier)

    def test_a_conforming_module_passes(self) -> None:
        data = module([
            ("wasi_snapshot_preview1", "fd_write"),
            ("wasi_snapshot_preview1", "fd_read"),
            ("wasi_snapshot_preview1", "proc_exit"),
        ])
        self.assertEqual(self.problems(data), [])

    def test_a_filesystem_import_is_refused(self) -> None:
        data = module([("wasi_snapshot_preview1", "path_open")])
        problems = self.problems(data)
        self.assertTrue(any("path_open" in p for p in problems), problems)

    def test_a_foreign_namespace_is_refused_whatever_the_field_name(self) -> None:
        """`env.fd_write` is not a WASI import, and must not be resolved as one."""
        data = module([("env", "fd_write")])
        problems = self.problems(data)
        self.assertTrue(any("env.fd_write" in p for p in problems), problems)

    def test_a_deferred_import_is_refused_not_soft_allowed(self) -> None:
        data = module([("wasi_snapshot_preview1", "clock_time_get")])
        problems = self.problems(data)
        self.assertTrue(any("clock_time_get" in p for p in problems), problems)

    def test_a_start_section_is_refused(self) -> None:
        data = module([("wasi_snapshot_preview1", "proc_exit")], start=True)
        problems = self.problems(data)
        self.assertTrue(any("секцію старту" in p for p in problems), problems)

    def test_missing_memory_export_is_refused(self) -> None:
        data = module([("wasi_snapshot_preview1", "proc_exit")], exports=("_start",))
        problems = self.problems(data)
        self.assertTrue(any("memory" in p for p in problems), problems)

    def test_a_component_is_not_a_core_module(self) -> None:
        data = b"\x00asm" + struct.pack("<I", 0x0D) + b"\x00"
        with self.assertRaises(self.module.NotWasm):
            self.problems(data)

    def test_not_wasm_at_all(self) -> None:
        with self.assertRaises(self.module.NotWasm):
            self.problems(b"#!/bin/sh\necho hello\n")

    def test_the_tier_must_exist(self) -> None:
        with self.assertRaises(KeyError):
            self.problems(module([]), tier="collector")


class CommandLineTests(unittest.TestCase):
    def run_script(self, data: bytes, *extra: str) -> subprocess.CompletedProcess:
        directory = tempfile.mkdtemp()
        path = Path(directory) / "module.wasm"
        path.write_bytes(data)
        return subprocess.run(
            [sys.executable, str(SCRIPT), str(path), *extra],
            capture_output=True, text=True,
        )

    def test_a_conforming_module_exits_zero(self) -> None:
        result = self.run_script(module([("wasi_snapshot_preview1", "fd_write")]))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("WASI-IMPORTS|ok", result.stdout)

    def test_a_violation_exits_one_and_names_it(self) -> None:
        result = self.run_script(module([("wasi_snapshot_preview1", "path_open")]))
        self.assertEqual(result.returncode, 1)
        self.assertIn("path_open", result.stderr)

    def test_a_non_module_exits_two_with_a_reason(self) -> None:
        result = self.run_script(b"not wasm")
        self.assertEqual(result.returncode, 2)
        self.assertIn("not-a-core-module", result.stderr)

    def test_a_missing_file_exits_two(self) -> None:
        result = subprocess.run(
            [sys.executable, str(SCRIPT), "/nonexistent/x.wasm"],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
