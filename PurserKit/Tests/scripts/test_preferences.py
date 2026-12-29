"""Tests that no test leaves preference files, and of the step of scripts/check that looks for them."""

import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "lib"))

import preferences  # noqa: E402

UUID = "0F8B6C1E-1111-4222-8333-444455556666"


class Preferences(unittest.TestCase):
    def test_no_test_keeps_its_preferences_on_disk(self):
        """Those of a name belong to everything the person runs: two test runs at the same time
        change each other's, and every run leaves files in ~/Library/Preferences."""
        found = [
            f"{path.relative_to(ROOT)}: use MemoryDefaults()"
            for path in sorted((ROOT / "Tests").rglob("*.swift"))
            if re.search(r"\bsuiteName:|UserDefaults\.standard\.set", path.read_text())
        ]
        self.assertEqual(found, [])


class Patterns(unittest.TestCase):
    def test_what_looks_like_a_tests_file(self):
        for name in (f"PurserKitTests.{UUID}", UUID, f"connect-test-{UUID}", f"accounts-folds-{UUID}",
                     f"io.github.mlamoure.Purser.tests.{UUID}", f"holdings-model-test-{UUID}", "shell-test"):
            self.assertTrue(preferences.OURS.fullmatch(f"{name}.plist"), name)
        for name in ("com.apple.dock", f"com.apple.thing.{UUID}", "io.github.mlamoure.Purser", "xctest"):
            self.assertFalse(preferences.OURS.fullmatch(f"{name}.plist"), name)


class Others(unittest.TestCase):
    """Check 10 runs swift-test as 12; check 20 is another checkout's."""

    OWN = "1 0 /sbin/launchd\n10 1 bash scripts/check\n11 10 bash scripts/check\n12 11 /x/bin/swift-test --package-path K\n"

    def test_its_own_tests_are_not_anothers(self):
        self.assertFalse(preferences.others_test(self.OWN, 10))

    def test_tests_of_another_checkout(self):
        for command in ("/x/bin/swift-test", "/x/pm/swiftpm-testing-helper --test-bundle-path /y",
                        "/x/bin/xcodebuild -scheme Check test-without-building", "/x/bin/xcodebuild -scheme Check test -quiet"):
            self.assertTrue(preferences.others_test(f"{self.OWN}20 1 bash\n21 20 {command}\n", 10), command)

    def test_a_build_is_no_test(self):
        for command in ("/x/bin/xcodebuild -scheme Check build-for-testing", "/x/bin/swift-build", "vim /x/swift-test.md"):
            self.assertFalse(preferences.others_test(f"{self.OWN}21 1 {command}\n", 10), command)


class Looks(unittest.TestCase):
    def test_a_new_file_and_one_written_again_fail(self):
        watch = preferences.Watch({"old.plist": 1, "again.plist": 1})
        watch.look({"old.plist": 1, "again.plist": 2, "new.plist": 1}, False)
        status, lines = watch.report()
        self.assertEqual(status, 1)
        self.assertEqual([line.split("/")[-1].split(":")[0] for line in lines], ["again.plist", "new.plist"])

    def test_a_file_that_is_gone_again_was_not_left(self):
        watch = preferences.Watch({})
        watch.look({"new.plist": 1}, False)
        watch.look({}, False)
        self.assertEqual(watch.report(), (0, []))

    def test_a_file_beside_anothers_tests_is_named_but_does_not_fail(self):
        watch = preferences.Watch({})
        watch.look({"during.plist": 1}, True)
        watch.look({"during.plist": 1, "just-after.plist": 1}, False)
        status, lines = watch.report()
        self.assertEqual((status, len(lines)), (0, 1))
        self.assertRegex(lines[0], "^note: 2 .*during.plist, just-after.plist")


@unittest.skipUnless(shutil.which("ps"), "CI's container has no ps; the watch runs on a Mac only")
class Watching(unittest.TestCase):
    """The program itself, on a home folder of its own."""

    def left(self, *names: str) -> tuple[int, str]:
        with tempfile.TemporaryDirectory() as home:
            folder = Path(home, "Library", "Preferences")
            folder.mkdir(parents=True)
            (folder / f"{UUID}.plist").touch()
            running = subprocess.Popen(
                [sys.executable, preferences.__file__, str(os.getpid())], env={**os.environ, "HOME": home},
                stdout=subprocess.PIPE, text=True)
            self.assertEqual(running.stdout.readline(), "watching\n")
            for name in names:
                (folder / name).touch()
            running.send_signal(signal.SIGTERM)
            said, _ = running.communicate(timeout=30)
            return running.returncode, said.strip()

    def test_nothing_new_passes(self):
        self.assertEqual(self.left("com.apple.dock.plist"), (0, ""))

    def test_a_new_file_is_named(self):
        # Other tests may run on this Mac meanwhile; then it is a note.
        status, said = self.left("shell-test.plist")
        self.assertIn("shell-test.plist", said)
        self.assertEqual(status, 1 if said.startswith("error: ") else 0)


if __name__ == "__main__":
    unittest.main()
