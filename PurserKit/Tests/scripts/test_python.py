"""Tests that every script runs with a Python that is new enough, or says what it needs."""

import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class FindingPython(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name)
        for tool in ("dirname", "mkdir", "bash"):
            (self.path / tool).symlink_to(self.which(tool))

    def which(self, tool: str) -> str:
        return subprocess.run(["bash", "-c", f"command -v {tool}"], capture_output=True, text=True).stdout.strip()

    def python(self, name: str, is_new: bool) -> None:
        """A Python that answers whether it is new enough, and says its name when it runs a script."""
        program = self.path / name
        program.write_text(f'#!/bin/sh\n[ "$1" = -c ] && exit {0 if is_new else 1}\necho "{name} $1"\n')
        program.chmod(0o755)

    def run_script(self, *command: str) -> subprocess.CompletedProcess:
        return subprocess.run(["/bin/bash", *command], cwd=ROOT, env={**os.environ, "PATH": str(self.path)},
                              capture_output=True, text=True)

    def test_an_old_python_first_on_the_path_is_passed_over(self):
        self.python("python3", False)
        self.python("python3.12", True)
        done = self.run_script("-c", 'source scripts/lib/python.sh; find_python && "$python" status')
        self.assertEqual((done.returncode, done.stderr), (0, ""))
        self.assertTrue(done.stdout.startswith("python3.12 "), done.stdout)

    def test_without_one_every_script_stops_with_one_sentence(self):
        self.python("python3", False)
        for script in ("check", "generate-api"):
            done = self.run_script(f"scripts/{script}")
            self.assertEqual((done.returncode, done.stdout), (1, ""), script)
            self.assertRegex(done.stderr, r"\Aerror: this needs Python 3\.10 or later [^\n]+\n\Z", script)

    def test_bootstrap_names_it(self):
        source = 'source scripts/lib/python.sh; find_python || echo "missing: $python_needed"'
        self.python("python3", False)
        self.assertIn("missing: Python 3.10 or later", self.run_script("-c", source).stdout)
        self.assertIn('find_python || need "$python_needed"', (ROOT / "scripts/bootstrap").read_text())

    def test_no_script_takes_the_first_python_there_is(self):
        for script in [p for p in (ROOT / "scripts").iterdir() if p.is_file()] + [ROOT / "scripts/lib/common.sh"]:
            lines = [line for line in script.read_text().splitlines() if not line.lstrip().startswith("#")]
            self.assertFalse([line for line in lines if re.search(r"\bpython3\b", line)], script.name)

    def test_the_real_one_is_new_enough(self):
        done = subprocess.run(["bash", "-c", 'source scripts/lib/python.sh; find_python && "$python" -V'],
                              cwd=ROOT, capture_output=True, text=True)
        version = tuple(map(int, done.stdout.split()[1].split(".")[:2]))
        self.assertGreaterEqual(version, (3, 10))
        self.assertGreaterEqual(sys.version_info[:2], (3, 10))


if __name__ == "__main__":
    unittest.main()
