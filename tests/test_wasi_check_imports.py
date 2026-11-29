# SPDX-License-Identifier: LicenseRef-Volnist
"""Перевірка імпортів мусить відмовляти — інакше вона нічого не варта.

Кожен тест будує wasm-модуль байтами вручну: компілятора в CI для цього не треба, а
синтетичний модуль дозволяє перевірити саме те, що треба, без залежності від того,
що згенерує fpc чи cml.
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "wasi-check-imports.py"
PROFILE = ROOT / "wasi" / "wasi-profile.snapshot.json"
ENTRY = ROOT / "scripts" / "wasi-conformance.sh"
CHAIN = ROOT / "scripts" / "wasi-chain.sh"
# Абсолютний шлях до bash: частина тестів підміняє PATH цілком, щоб прибрати
# рушій WASI, і тоді `bash` за іменем уже не знайти.
BASH = shutil.which("bash") or "/bin/bash"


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
            generator.build(extra_imports=("path_open",)),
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

    def test_the_collector_fixture_passes_only_the_collector_tier(self) -> None:
        """The tier the ecosystem added had no module to exercise it."""
        spec = importlib.util.spec_from_file_location("wasi_check", SCRIPT)
        module = importlib.util.module_from_spec(spec)
        assert spec.loader is not None
        spec.loader.exec_module(module)
        profile = json.loads(PROFILE.read_text(encoding="utf-8"))
        data = (self.FIXTURES / "collector-ok.wasm").read_bytes()

        self.assertEqual(module.check(data, profile, "collector"), [])
        witness_problems = module.check(data, profile, "witness")
        self.assertEqual(len(witness_problems), 5, witness_problems)
        for name in ("path_open", "fd_prestat_get", "fd_prestat_dir_name",
                     "path_filestat_get", "fd_close"):
            with self.subTest(import_name=name):
                self.assertTrue(any(name in p for p in witness_problems), name)

    def test_the_collector_fixture_matches_its_generator(self) -> None:
        generator = self.load_generator()
        self.assertEqual(
            (self.FIXTURES / "collector-ok.wasm").read_bytes(),
            generator.build(
                extra_imports=(
                    "path_open",
                    "fd_prestat_get",
                    "fd_prestat_dir_name",
                    "path_filestat_get",
                    "fd_close",
                )
            ),
        )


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


class ConformanceEntryPointTests(unittest.TestCase):
    """The entry point is the whole adoption surface, so its exit codes are a contract.

    Every case runs the script the way a consumer would: the files copied into an
    otherwise empty directory, invoked from that directory. The failure this class
    guards against is "it only works inside this repository".
    """

    def setUp(self) -> None:
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir, True)
        shutil.copy2(SCRIPT, self.dir / "wasi-check-imports.py")
        shutil.copy2(PROFILE, self.dir / "wasi-profile.snapshot.json")
        shutil.copy2(ENTRY, self.dir / "wasi-conformance.sh")

    # --- helpers ----------------------------------------------------------
    def write_module(self, data: bytes, name: str = "module.wasm") -> Path:
        path = self.dir / name
        path.write_bytes(data)
        return path

    def run_entry(self, *args: str, env: dict | None = None) -> subprocess.CompletedProcess:
        environment = dict(os.environ)
        if env:
            environment.update(env)
        return subprocess.run(
            [BASH, str(self.dir / "wasi-conformance.sh"), *args],
            cwd=str(self.dir), capture_output=True, text=True, env=environment,
        )

    def summary(self, result: subprocess.CompletedProcess) -> str:
        lines = [
            line for line in result.stdout.splitlines()
            if line.startswith("WASI-CONFORMANCE|")
        ]
        self.assertEqual(len(lines), 1, result.stdout + result.stderr)
        return lines[0]

    def profile_line(self, result: subprocess.CompletedProcess) -> str:
        lines = [
            line for line in result.stdout.splitlines()
            if line.startswith("WASI-PROFILE|")
        ]
        self.assertEqual(len(lines), 1, result.stdout + result.stderr)
        return lines[0]

    def write_profile(self, **changes: object) -> None:
        profile = json.loads(PROFILE.read_text(encoding="utf-8"))
        profile.update(changes)
        (self.dir / "wasi-profile.snapshot.json").write_text(
            json.dumps(profile, ensure_ascii=False), encoding="utf-8"
        )

    def fake_runtime(self, body: str) -> dict:
        """Put a stand-in `wasmtime` first on PATH so the run path is deterministic."""
        bindir = self.dir / "bin"
        bindir.mkdir(exist_ok=True)
        script = bindir / "wasmtime"
        script.write_text("#!/usr/bin/env bash\n" + body + "\n", encoding="utf-8")
        script.chmod(0o755)
        return {"PATH": str(bindir) + os.pathsep + os.environ.get("PATH", "")}

    def minimal_path(self) -> dict:
        """A PATH with the tools the entry point needs and no WASI runtime at all."""
        bindir = self.dir / "minbin"
        bindir.mkdir(exist_ok=True)
        for tool in ("python3", "grep", "head", "mktemp", "dirname", "rm"):
            found = shutil.which(tool)
            self.assertIsNotNone(found, f"потрібен {tool} для цього тесту")
            link = bindir / tool
            if not link.exists():
                link.symlink_to(found)
        return {"PATH": str(bindir)}

    def fields(self, line: str) -> dict:
        parts = line.split("|")
        result: dict[str, str] = {}
        for part in parts[2:]:
            key, _, value = part.partition("=")
            result[key] = value
        return result

    # --- exit codes -------------------------------------------------------
    def test_a_conforming_module_exits_zero(self) -> None:
        self.write_module(module([("wasi_snapshot_preview1", "fd_write")]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        fields = self.fields(self.summary(result))
        self.assertEqual(fields["tier"], "witness")
        self.assertEqual(fields["run"], "skipped")
        self.assertEqual(fields["imports"], "1")

    def test_a_refused_module_exits_one_and_names_the_import(self) -> None:
        self.write_module(module([("wasi_snapshot_preview1", "path_open")]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 1)
        summary = self.summary(result)
        self.assertIn("WASI-CONFORMANCE|refused", summary)
        self.assertIn("path_open", summary)
        self.assertIn("path_open", result.stderr)

    def test_a_non_module_exits_two_with_a_reason(self) -> None:
        (self.dir / "notes.txt").write_text("#!/bin/sh\n", encoding="utf-8")
        result = self.run_entry("notes.txt", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 2)
        self.assertIn("reason=not-a-core-module", self.summary(result))

    def test_a_missing_module_exits_two(self) -> None:
        result = self.run_entry("absent.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 2)
        self.assertIn("reason=missing", self.summary(result))

    def test_a_missing_profile_exits_four(self) -> None:
        self.write_module(module([]))
        result = self.run_entry(
            "module.wasm", "--tier", "witness", "--profile", "absent.json", "--no-run"
        )
        self.assertEqual(result.returncode, 4)
        self.assertIn("WASI-CONFORMANCE|profile-missing", self.summary(result))

    def test_a_truncated_profile_exits_four_not_one(self) -> None:
        """A broken snapshot must not read as a refusal of the module."""
        (self.dir / "wasi-profile.snapshot.json").write_text(
            '{"ratified": false, "tiers": {', encoding="utf-8"
        )
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 4, result.stderr)
        self.assertIn("reason=unparseable", self.summary(result))

    def test_an_unknown_tier_is_a_setup_error_not_a_refusal(self) -> None:
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "no-such-tier", "--no-run")
        self.assertEqual(result.returncode, 64, result.stderr)
        self.assertIn("reason=unknown-tier", self.summary(result))

    def test_a_missing_expected_line_skips_execution_visibly(self) -> None:
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness")
        self.assertEqual(result.returncode, 0, result.stderr)
        fields = self.fields(self.summary(result))
        self.assertEqual(fields["run"], "skipped")
        self.assertIn(fields["reason"], {"disabled", "no-runtime", "no-expected-line"})

    def test_without_any_runtime_the_skip_is_named(self) -> None:
        self.write_module(module([]))
        result = self.run_entry(
            "module.wasm", "--tier", "witness", "--expected", "x", env=self.minimal_path()
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        fields = self.fields(self.summary(result))
        self.assertEqual(fields["run"], "skipped")
        self.assertEqual(fields["reason"], "no-runtime")

    def test_a_matching_runtime_output_exits_zero(self) -> None:
        self.write_module(module([]))
        result = self.run_entry(
            "module.wasm", "--tier", "witness", "--expected", "WASI-WITNESS|ok",
            env=self.fake_runtime('echo "WASI-WITNESS|ok"'),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        fields = self.fields(self.summary(result))
        self.assertEqual(fields["run"], "ok")
        self.assertEqual(fields["runtime"], "wasmtime")

    def test_a_mismatched_runtime_output_exits_three(self) -> None:
        """Conforming but not executing as promised is its own verdict, not a refusal."""
        self.write_module(module([]))
        result = self.run_entry(
            "module.wasm", "--tier", "witness", "--expected", "WASI-WITNESS|ok",
            env=self.fake_runtime('echo "щось інше"'),
        )
        self.assertEqual(result.returncode, 3, result.stderr)
        summary = self.summary(result)
        self.assertIn("WASI-CONFORMANCE|execution-failed", summary)
        self.assertIn("reason=mismatch", summary)

    def test_a_crashing_runtime_exits_three(self) -> None:
        self.write_module(module([]))
        result = self.run_entry(
            "module.wasm", "--tier", "witness", "--expected", "x",
            env=self.fake_runtime('echo "trap" >&2; exit 134'),
        )
        self.assertEqual(result.returncode, 3, result.stderr)
        self.assertIn("reason=runtime-exit-134", self.summary(result))

    # --- honesty of the ratified claim ------------------------------------
    def test_the_committed_snapshot_is_reported_as_a_proposal(self) -> None:
        """The vendored profile says ratified=false; the output must say so too."""
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        profile = self.profile_line(result)
        self.assertIn("ratified=false", profile)
        self.assertIn("honest=yes", profile)
        self.assertIn("status=proposal-awaiting-owner-ratification", profile)
        self.assertIn("ratified=false", self.summary(result))
        self.assertNotIn("ratified=true", result.stdout)

    def test_a_claim_of_ratification_that_status_denies_is_not_repeated(self) -> None:
        """`ratified: true` next to a proposal status is an unbacked claim.

        It is reported as `unverified` — the consumer must not be able to read a
        proposal as a ratified contract, whatever the file says.
        """
        self.write_profile(ratified=True)
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ratified=unverified", result.stdout)
        self.assertIn("honest=no", result.stdout)
        self.assertNotIn("ratified=true", result.stdout)
        self.assertIn("суперечить", result.stderr)

    def test_a_claim_of_ratification_without_a_source_commit_is_not_repeated(self) -> None:
        profile = json.loads(PROFILE.read_text(encoding="utf-8"))
        profile["ratified"] = True
        profile["status"] = "ratified-by-owner"
        profile["source"] = {"repository": "juv4uk/wsm-target-contract"}
        (self.dir / "wasi-profile.snapshot.json").write_text(
            json.dumps(profile, ensure_ascii=False), encoding="utf-8"
        )
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertIn("ratified=unverified", result.stdout)
        self.assertNotIn("ratified=true", result.stdout)

    def test_a_corroborated_ratification_is_reported_as_true(self) -> None:
        """The check must be able to say `true` when the profile really says so."""
        self.write_profile(ratified=True, status="ratified-by-owner")
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ratified=true", self.summary(result))
        self.assertIn("honest=yes", result.stdout)
        self.assertNotIn("суперечить", result.stderr)

    def test_a_denial_next_to_a_ratified_status_is_also_flagged(self) -> None:
        self.write_profile(ratified=False, status="ratified-by-owner")
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertIn("honest=no", result.stdout)
        self.assertIn("ratified=unverified", result.stdout)

    def test_a_profile_without_the_boolean_is_not_a_profile(self) -> None:
        profile = json.loads(PROFILE.read_text(encoding="utf-8"))
        del profile["ratified"]
        (self.dir / "wasi-profile.snapshot.json").write_text(
            json.dumps(profile, ensure_ascii=False), encoding="utf-8"
        )
        self.write_module(module([]))
        result = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        self.assertEqual(result.returncode, 4)
        self.assertIn("reason=not-a-profile", self.summary(result))

    # --- the summary is the machine surface -------------------------------
    def test_the_summary_line_carries_the_verdict_and_the_tier(self) -> None:
        self.write_module(module([
            ("wasi_snapshot_preview1", "fd_write"),
            ("wasi_snapshot_preview1", "path_open"),
        ]))
        refused = self.run_entry("module.wasm", "--tier", "witness", "--no-run")
        allowed = self.run_entry("module.wasm", "--tier", "collector", "--no-run")
        self.assertEqual(refused.returncode, 1)
        self.assertEqual(allowed.returncode, 0, allowed.stderr)
        self.assertIn("tier=witness", self.summary(refused))
        self.assertIn("tier=collector", self.summary(allowed))
        for line in (self.summary(refused), self.summary(allowed)):
            self.assertTrue(line.startswith("WASI-CONFORMANCE|"), line)
            self.assertNotIn("  ", line)


class ChainTests(unittest.TestCase):
    """The chain's contract is which step it stops at, not only whether it fails.

    A chain that reports "failed" without naming the step teaches the next line
    nothing, and the two defects real records already carried — absolute sandbox
    paths, an empty allowlist — were both invisible for exactly that reason. So
    every case here asserts the step number and the machine-readable reason.

    The record steps need `juv4uk/ecosystem` in the tree (or `WASI_ECOSYSTEM`).
    They are skipped, not faked, when it is absent: a chain validated against a
    stub generator would be validated against nothing.
    """

    def setUp(self) -> None:
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.out = self.dir / "record.json"

    def ecosystem(self) -> Path | None:
        candidate = os.environ.get("WASI_ECOSYSTEM")
        if candidate and (Path(candidate) / "tools" / "wasi_record_from_wasm.py").is_file():
            return Path(candidate)
        sibling = ROOT.parent / "ecosystem"
        if (sibling / "tools" / "wasi_record_from_wasm.py").is_file():
            return sibling
        return None

    def run_chain(self, *args: str, env: dict | None = None) -> subprocess.CompletedProcess:
        environment = dict(os.environ)
        if env:
            environment.update(env)
        return subprocess.run(
            [BASH, str(CHAIN), *args],
            cwd=str(ROOT), capture_output=True, text=True, env=environment,
        )

    def stopped(self, result: subprocess.CompletedProcess) -> dict:
        lines = [
            line for line in result.stdout.splitlines()
            if line.startswith("WASI-CHAIN|stopped|")
        ]
        self.assertEqual(len(lines), 1, result.stdout + result.stderr)
        return self.fields(lines[0])

    def fields(self, line: str) -> dict:
        result: dict[str, str] = {}
        for part in line.split("|")[2:]:
            key, _, value = part.partition("=")
            result[key] = value
        return result

    def fake_runtime(self, body: str) -> dict:
        bindir = self.dir / "bin"
        bindir.mkdir(exist_ok=True)
        script = bindir / "wasmtime"
        script.write_text("#!/usr/bin/env bash\n" + body + "\n", encoding="utf-8")
        script.chmod(0o755)
        return {"PATH": str(bindir) + os.pathsep + os.environ.get("PATH", "")}

    def minimal_path(self) -> dict:
        """Everything the chain needs except a WASI runtime."""
        bindir = self.dir / "minbin"
        bindir.mkdir(exist_ok=True)
        tools = ("bash", "python3", "grep", "head", "tail", "sed", "mktemp", "dirname",
                 "basename", "mkdir", "rm", "mv", "tr", "wc", "cat", "git")
        for tool in tools:
            found = shutil.which(tool)
            self.assertIsNotNone(found, f"потрібен {tool} для цього тесту")
            link = bindir / tool
            if not link.exists():
                link.symlink_to(found)
        return {"PATH": str(bindir)}

    # --- step 1 -----------------------------------------------------------
    def test_a_refused_module_stops_at_step_one(self) -> None:
        result = self.run_chain(
            "wasi/fixtures/witness-refused.wasm",
            "--expected", "WASI-WITNESS|ok", "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 1, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "1")
        self.assertEqual(fields["reason"], "refused")
        self.assertFalse(self.out.exists(), "запис не має з'являтися після відмови профілю")

    def test_a_missing_module_stops_at_step_one(self) -> None:
        result = self.run_chain("wasi/fixtures/absent.wasm", "--out", str(self.out))
        self.assertEqual(result.returncode, 2, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "1")
        self.assertEqual(fields["reason"], "unreadable")

    # --- step 2 -----------------------------------------------------------
    def test_a_mismatched_run_stops_at_step_two(self) -> None:
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm",
            "--expected", "WASI-WITNESS|ok", "--out", str(self.out),
            env=self.fake_runtime('echo "щось інше"'),
        )
        self.assertEqual(result.returncode, 3, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "2")
        self.assertEqual(fields["reason"], "mismatch")
        self.assertFalse(self.out.exists())

    def test_without_a_runtime_the_chain_stops_before_the_record(self) -> None:
        """A record naming a runtime that never ran would be the defect, not the fix."""
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm",
            "--expected", "WASI-WITNESS|ok", "--out", str(self.out),
            env=self.minimal_path(),
        )
        self.assertEqual(result.returncode, 9, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "2")
        self.assertEqual(fields["reason"], "no-runtime")
        self.assertFalse(self.out.exists())

    # --- step 3: the record is not invented --------------------------------
    def test_without_the_ecosystem_the_chain_stops_before_the_record(self) -> None:
        absent = self.dir / "no-ecosystem"
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm",
            "--ecosystem", str(absent), "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 5, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "3")
        self.assertEqual(fields["reason"], "ecosystem-missing")
        self.assertFalse(self.out.exists(), "без інструментів екосистеми запису бути не має")

    def test_a_directory_without_the_generator_is_treated_as_absent(self) -> None:
        """`tools/` present but the generator missing is still "no tooling"."""
        hollow = self.dir / "hollow-ecosystem"
        (hollow / "tools").mkdir(parents=True)
        (hollow / "tools" / "wasi_evidence.py").write_text("", encoding="utf-8")
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm",
            "--ecosystem", str(hollow), "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 5, result.stderr)
        self.assertEqual(self.stopped(result)["reason"], "ecosystem-missing")
        self.assertFalse(self.out.exists())

    def test_the_chain_does_not_invent_the_oracle_or_the_baseline(self) -> None:
        """The generator leaves both fields empty on purpose; the caller states them."""
        hollow = self.dir / "generator-ecosystem"
        (hollow / "tools").mkdir(parents=True)
        (hollow / "tools" / "wasi_record_from_wasm.py").write_text("", encoding="utf-8")
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm",
            "--ecosystem", str(hollow), "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 64, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "3")
        self.assertEqual(fields["reason"], "missing-oracle-or-baseline")
        self.assertFalse(self.out.exists())

    def test_a_failing_generator_stops_at_step_three(self) -> None:
        """A generator that dies must not leave a half-written record behind."""
        hollow = self.dir / "broken-generator-ecosystem"
        (hollow / "tools").mkdir(parents=True)
        (hollow / "tools" / "wasi_record_from_wasm.py").write_text(
            "import sys\nsys.exit(3)\n", encoding="utf-8"
        )
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm", "--oracle", "o", "--baseline", "b",
            "--ecosystem", str(hollow), "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 6, result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "3")
        self.assertEqual(fields["reason"], "generator-failed")
        self.assertFalse(self.out.exists())

    # --- steps 4 and 5: against the real tooling ---------------------------
    def test_an_absolute_artifact_path_fails_the_record_check(self) -> None:
        """The defect two real records carried: a path only its author could resolve."""
        ecosystem = self.ecosystem()
        if ecosystem is None:
            self.skipTest("juv4uk/ecosystem не знайдено: перевірку запису нема на чому прогнати")
        outside = Path(tempfile.mkdtemp()) / "outside.wasm"
        self.addCleanup(shutil.rmtree, outside.parent, True)
        shutil.copy2(ROOT / "wasi" / "fixtures" / "witness-ok.wasm", outside)
        result = self.run_chain(
            str(outside), "--expected", "WASI-WITNESS|ok",
            "--oracle", "фікстура", "--baseline", "фікстура",
            "--ecosystem", str(ecosystem), "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 7, result.stdout + result.stderr)
        fields = self.stopped(result)
        self.assertEqual(fields["step"], "4")
        self.assertEqual(fields["reason"], "absolute-path")
        self.assertIn("artifact.path", result.stdout)

    def test_a_complete_run_writes_a_record_that_passes_its_own_check(self) -> None:
        ecosystem = self.ecosystem()
        if ecosystem is None:
            self.skipTest("juv4uk/ecosystem не знайдено: повний ланцюг нема на чому прогнати")
        result = self.run_chain(
            "wasi/fixtures/witness-ok.wasm", "--expected", "WASI-WITNESS|ok",
            "--oracle", "wasi/make-fixtures.py", "--baseline", "нативний білд",
            "--ecosystem", str(ecosystem), "--out", str(self.out),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(self.out.is_file())
        record = json.loads(self.out.read_text(encoding="utf-8"))
        self.assertEqual(record["imports"]["observed"],
                         ["wasi_snapshot_preview1.fd_write", "wasi_snapshot_preview1.proc_exit"])
        self.assertTrue(record["imports"]["allowlist"], "allowlist не може бути порожнім")
        self.assertEqual(record["artifact"]["path"], "wasi/fixtures/witness-ok.wasm")
        self.assertEqual(record["artifact_role"], "method-fixture")
        self.assertTrue(record["oracle"]["agrees"])
        self.assertIn("imports.allowlist", " ".join(record["gaps"]))
        self.assertIn("WASI-CHAIN|ok|", result.stdout)


if __name__ == "__main__":
    unittest.main()
