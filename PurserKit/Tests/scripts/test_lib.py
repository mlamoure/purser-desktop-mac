"""Tests of scripts/lib: what a failed check prints, and the version rule."""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts" / "lib"))

import check_version  # noqa: E402
import errors  # noqa: E402

ROOT = "/work/purser"


class Errors(unittest.TestCase):
    def one(self, line: str) -> list[str]:
        return errors.report(f"noise\n{line}\nmore noise\n", ROOT)

    def test_a_compiler_error_keeps_its_place_relative_to_the_repository(self):
        line = "App/Purser/App/main.swift:3:5: error: cannot find 'x' in scope"
        self.assertEqual(self.one(f"{ROOT}/{line}"), [line])

    def test_a_swift_testing_failure(self):
        line = "✘ Test adds() recorded an issue at SumTests.swift:9:5: Expectation failed: 1 == 2"
        self.assertEqual(self.one(line), [line])

    def test_an_xctest_failure(self):
        line = "tests/app/A.swift:9: error: -[Tests.A testB] : XCTAssertTrue failed"
        self.assertEqual(self.one(line), [line])

    def test_an_error_without_a_place(self):
        self.assertEqual(self.one("error: no such module 'Example'"), ["error: no such module 'Example'"])

    def test_an_error_inside_a_macro_is_in_colour(self):
        line = "macro expansion #expect:1:42: \x1b[1;31merror: \x1b[1;39mno such thing\x1b[0;0m"
        self.assertEqual(self.one(line), ["macro expansion #expect:1:42: error: no such thing"])

    def test_an_error_printed_twice_is_reported_once(self):
        line = "A.swift:1:1: error: twice"
        self.assertEqual(errors.report(f"{line}\n{line}\n", ROOT), [line])

    def test_warnings_and_passes_are_left_out(self):
        text = "A.swift:1:1: warning: quiet\n✔ Test adds() passed\nA.swift:2:1: error: loud\n"
        self.assertEqual(errors.report(text, ROOT), ["A.swift:2:1: error: loud"])

    def test_at_most_the_limit_of_lines(self):
        text = "\n".join(f"A.swift:{n}:1: error: e" for n in range(1, 200))
        lines = errors.report(text, ROOT)
        self.assertEqual(len(lines), errors.LIMIT)
        self.assertIn("140 more", lines[-1])

    def test_without_a_limit_every_line(self):
        text = "\n".join(f"A.swift:{n}:1: error: e" for n in range(1, 200))
        self.assertEqual(len(errors.report(text, ROOT, limit=None)), 199)

    def test_an_unknown_failure_shows_the_end_of_the_log(self):
        lines = errors.report("\n".join(f"line {n}" for n in range(100)), ROOT)
        self.assertEqual(lines[-1], "line 99")
        self.assertEqual(len(lines), errors.TAIL + 1)


class FailedStep(unittest.TestCase):
    """`step` in a copy of scripts/lib, whose logs go beside that copy."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        shutil.copytree(
            Path(__file__).resolve().parents[2] / "scripts" / "lib", self.root / "scripts" / "lib")

    def step(self, said: str, exit_code: int) -> str:
        script = 'source "$(dirname "$0")/lib/common.sh"; step tests tests bash -c "$1"'
        command = f"echo '{said}'; exit {exit_code}"
        return subprocess.run(
            ["bash", "-c", script, str(self.root / "scripts/check"), command], capture_output=True, text=True).stdout

    def kept(self, kind: str) -> list[str]:
        return [p.read_text() for p in sorted((self.root / "build/logs").glob(f"failed-*.{kind}"))]

    def test_a_second_failure_does_not_overwrite_the_first(self):
        first = "✘ Test adds() recorded an issue at SumTests.swift:9:5: 1 == 2"
        second = "✘ Test takes() recorded an issue at SumTests.swift:19:5: 3 == 4"
        self.assertIn("kept: build/logs/failed-", self.step(first, 1))
        self.step(second, 1)
        self.assertCountEqual(self.kept("txt"), [first + "\n", second + "\n"])
        self.assertCountEqual(self.kept("log"), [first + "\n", second + "\n"])

    def test_a_step_that_passes_keeps_nothing(self):
        self.assertIn("ok    tests", self.step("fine", 0))
        self.assertEqual(self.kept("*"), [])

    def test_a_script_of_another_repository_keeps_its_logs_there(self):
        with tempfile.TemporaryDirectory() as folder:
            app = Path(folder).resolve()
            (app / "scripts").mkdir()
            script = f'source "{self.root}/scripts/lib/common.sh"; echo "$root"; step tests tests false'
            said = subprocess.run(["bash", "-c", script, str(app / "scripts/check")],
                                  capture_output=True, text=True).stdout
            self.assertEqual(said.splitlines()[0], str(app))
            self.assertEqual(len(list((app / "build/logs").glob("failed-*.txt"))), 1)
        self.assertEqual(self.kept("*"), [])


class Version(unittest.TestCase):
    def problems(self, version: str, build: str = "1", api: str = "2026.12.9") -> list[str]:
        config = f"// note\nMARKETING_VERSION = {version}\nCURRENT_PROJECT_VERSION = {build}\n"
        return check_version.problems(config, api)

    def test_the_supported_release_passes(self):
        self.assertEqual(self.problems("2026.12.9"), [])

    def test_another_release_than_the_api_fails(self):
        self.assertIn("2026.12.8", self.problems("2026.12.8")[0])

    def test_only_calver_is_accepted(self):
        for version in ["", "1.0", "2026.13.1", "2026.05.1", "2026.12.09", "2026.12.9-beta"]:
            self.assertEqual(len(self.problems(version, api=version)), 1, version)

    def test_the_release_of_the_api_must_be_one(self):
        self.assertEqual(check_version.release_problems("2026.12.9"), [])
        self.assertEqual(len(check_version.release_problems("0.1.0")), 1)

    def test_the_checked_in_file_passes(self):
        self.assertEqual(check_version.main([]), 0)

    def test_the_build_number_is_a_whole_number_from_1(self):
        for build in ["", "0", "1.2", "a"]:
            self.assertEqual(len(self.problems("2026.12.9", build)), 1, build)


if __name__ == "__main__":
    unittest.main()
