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
        """An unknown tier must be an error, not a silent fallback to witness."""
        with self.assertRaises(KeyError):
            self.problems(module([]), tier="no-such-tier")

    def test_a_collector_module_passes_the_collector_tier(self) -> None:
        """The six FPC readers need a preopened tree; that is the collector tier."""
        data = module([
            ("wasi_snapshot_preview1", "fd_write"),
            ("wasi_snapshot_preview1", "path_open"),
            ("wasi_snapshot_preview1", "fd_prestat_get"),
            ("wasi_snapshot_preview1", "fd_close"),
            ("wasi_snapshot_preview1", "proc_exit"),
        ])
        self.assertEqual(self.problems(data, tier="collector"), [])

    def test_a_collector_module_fails_the_witness_tier_naming_the_tier(self) -> None:
        """A stronger tier's import is not a soft allow under a weaker one."""
        data = module([("wasi_snapshot_preview1", "path_open")])
        problems = self.problems(data, tier="witness")
        self.assertTrue(any("path_open" in p and "witness" in p for p in problems), problems)

    def test_a_write_import_fails_both_tiers(self) -> None:
        data = module([("wasi_snapshot_preview1", "path_unlink_file")])
        for tier in ("witness", "collector"):
            with self.subTest(tier=tier):
                problems = self.problems(data, tier=tier)
                self.assertTrue(any("path_unlink_file" in p for p in problems), problems)

    def test_ambient_authority_is_refused_in_the_collector_tier_too(self) -> None:
        """environ_get hands the module the host's own credentials and paths."""
        data = module([("wasi_snapshot_preview1", "environ_get")])
        problems = self.problems(data, tier="collector")
        self.assertTrue(any("environ_get" in p for p in problems), problems)

    def test_fd_readdir_is_refused_because_directory_order_is_unspecified(self) -> None:
        """Two hosts with byte-identical trees could hand entries in different orders."""
        data = module([("wasi_snapshot_preview1", "fd_readdir")])
        problems = self.problems(data, tier="collector")
        self.assertTrue(any("fd_readdir" in p for p in problems), problems)

    def test_the_snapshot_records_its_source_commit(self) -> None:
        """A vendored copy that cannot be traced to a commit is a rumour."""
        self.assertEqual(self.profile["source"]["repository"], "juv4uk/wsm-target-contract")
        self.assertTrue(self.profile["source"]["commit"])
        self.assertFalse(self.profile["ratified"])


class FixtureTests(unittest.TestCase):
    """The committed fixtures must be exactly what the generator produces.

    A hand-committed binary drifts: someone regenerates, forgets to commit, and the
    fixture stops matching the code that documents it. This test is the link.
    """

    FIXTURES = ROOT / "wasi" / "fixtures"
    GENERATOR = ROOT / "wasi" / "make-fixtures.py"

    def load_generator(self):
        spec = importlib.util.spec_from_file_location("make_fixtures", self.GENERATOR)
        module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(module)
        return module

    def test_the_fixtures_match_the_generator(self) -> None:
        generator = self.load_generator()
        self.assertEqual(
            (self.FIXTURES / "witness-ok.wasm").read_bytes(), generator.build()
        )
        self.assertEqual(
            (self.FIXTURES / "witness-refused.wasm").read_bytes(),
            generator.build(extra_import="path_open"),
        )

    def test_the_conforming_fixture_passes_the_checker(self) -> None:
        spec = importlib.util.spec_from_file_location("wasi_check", SCRIPT)
        module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(module)
        profile = json.loads(PROFILE.read_text(encoding="utf-8"))
        data = (self.FIXTURES / "witness-ok.wasm").read_bytes()
        self.assertEqual(module.check(data, profile, "witness"), [])

    def test_the_refused_fixture_is_refused_and_would_still_run(self) -> None:
        """The point of the second fixture: running is not conforming.

        It declares the same code as the first one plus an unused `path_open`
        import, so a host that only checks "did it print the right line" accepts a
        module the profile refuses.
        """
        spec = importlib.util.spec_from_file_location("wasi_check", SCRIPT)
        module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(module)
        profile = json.loads(PROFILE.read_text(encoding="utf-8"))
        data = (self.FIXTURES / "witness-refused.wasm").read_bytes()
        problems = module.check(data, profile, "witness")
        self.assertTrue(any("path_open" in p for p in problems), problems)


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
