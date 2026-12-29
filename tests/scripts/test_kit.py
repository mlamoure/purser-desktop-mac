"""Tests of how the scripts and the recording tools find the PurserKit package."""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHARED = 'echo "shared functions of $(cat "$kit/said")"\n'


def git(folder: Path, *arguments: str) -> str:
    who = ["-c", "user.name=Example", "-c", "user.email=person@example.com", "-c", "commit.gpgsign=false"]
    return subprocess.run(["git", "-C", folder, *who, *arguments], check=True, capture_output=True,
                          text=True).stdout.strip()


class FindingTheKit(unittest.TestCase):
    """scripts/lib/kit.sh in an app of its own, whose package is a repository in the next folder."""

    def setUp(self):
        folder = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.app, self.package = folder / "app", folder / "purser-kit-swift"
        (self.app / "scripts/lib").mkdir(parents=True)
        shutil.copy(ROOT / "scripts/lib/kit.sh", self.app / "scripts/lib")
        (self.package / "scripts/lib").mkdir(parents=True)
        (self.package / "scripts/lib/common.sh").write_text(SHARED)
        git(self.package, "init", "-q", "-b", "main")
        self.first = self.commit("the first")

    def commit(self, said: str) -> str:
        (self.package / "said").write_text(said)
        git(self.package, "add", "-A")
        git(self.package, "commit", "-qm", said)
        return git(self.package, "rev-parse", "HEAD")

    def pin(self, revision: str) -> None:
        (self.app / "project.yml").write_text(
            f"packages:\n  PurserKit:\n    url: {self.package}\n    revision: {revision}\n")

    def find(self, path: str | None = None) -> subprocess.CompletedProcess:
        environment = {k: v for k, v in os.environ.items() if k != "PURSERKIT_PATH"}
        if path is not None:
            environment["PURSERKIT_PATH"] = path
        return subprocess.run(["bash", "-euo", "pipefail", "-c", "source scripts/lib/kit.sh", "scripts/check"],
                              cwd=self.app, env=environment, capture_output=True, text=True)

    def assertStops(self, done: subprocess.CompletedProcess, words: str) -> None:
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertRegex(done.stderr, rf"\Aerror: [^\n]*{words}[^\n]*\n\Z")

    def test_the_package_inside_the_published_source_is_used(self):
        shutil.copytree(self.package, self.app / "PurserKit")
        (self.app / "project.yml").write_text("packages:\n  PurserKit:\n    path: PurserKit\n")
        self.assertEqual(self.find().stdout, "shared functions of the first\n")
        self.assertEqual(self.find("../purser-kit-swift").stdout, "shared functions of the first\n")

    def test_the_pinned_revision_is_used_and_a_new_pin_replaces_it(self):
        second = self.commit("the second")
        for revision, said in ((self.first, "the first"), (second, "the second"), (self.first, "the first")):
            self.pin(revision)
            self.assertEqual(self.find().stdout, f"shared functions of {said}\n")

    def test_once_fetched_it_needs_no_network(self):
        self.pin(self.first)
        self.find()
        self.package.rename(self.package.with_name("gone"))
        self.assertEqual(self.find().returncode, 0)

    def test_a_package_that_cannot_be_fetched_is_one_sentence(self):
        self.pin(self.first)
        self.package.rename(self.package.with_name("gone"))
        self.assertStops(self.find(), "cannot be fetched from ")

    def test_a_revision_that_is_not_on_main_is_refused(self):
        git(self.package, "switch", "-qc", "feature/unmerged")
        self.pin(self.commit("unmerged"))
        self.assertStops(self.find(), "not on that package's main")

    def test_a_branch_is_no_pin(self):
        self.pin("main")
        self.assertStops(self.find(), "full commit id")

    def test_a_local_checkout_is_used_as_it_is(self):
        self.pin(self.first)
        (self.package / "said").write_text("work in progress")
        self.assertEqual(self.find("../purser-kit-swift").stdout, "shared functions of work in progress\n")
        self.assertFalse((self.app / "build").exists())

    def test_a_path_that_is_no_checkout_is_one_sentence(self):
        self.pin(self.first)
        self.assertStops(self.find("../nowhere"), "PURSERKIT_PATH")


class RecordingTools(unittest.TestCase):
    def test_they_refuse_without_a_checkout_to_write_to(self):
        environment = {k: v for k, v in os.environ.items() if k != "PURSERKIT_PATH"}
        tools = sorted((ROOT / "tests/ui/server").glob("record*.py")) + [ROOT / "tests/ui/server/attention.py"]
        self.assertGreater(len(tools), 10)
        for tool in tools:
            with self.subTest(tool.name):
                done = subprocess.run([sys.executable, "-B", tool], env=environment, capture_output=True, text=True)
                self.assertEqual((done.returncode, done.stdout), (1, ""))
                self.assertRegex(done.stderr, r"\ASet PURSERKIT_PATH to [^\n]+\n\Z")


if __name__ == "__main__":
    unittest.main()
