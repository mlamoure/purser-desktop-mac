"""Tests of the step of scripts/check that looks for windows the tests put on a screen."""

import os
import signal
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "lib"))

import windows  # noqa: E402

BUILD = "/work/one/build"
XCTEST = "/Applications/Xcode.app/Contents/Developer/Agents/xctest"
PROCESSES = f"""1 0 /sbin/launchd
10 1 bash scripts/check
11 10 /usr/bin/swift-test --scratch-path build
20 1 {XCTEST}
30 1 /System/Applications/Mail.app/Contents/MacOS/Mail
"""


def whose(pid, owner, files=""):
    return windows.whose(pid, owner, PROCESSES, files, 10, BUILD)


class Whose(unittest.TestCase):
    def test_a_test_process_is_known_by_the_bundle_it_has_loaded(self):
        self.assertEqual(whose(20, "xctest", f"n{BUILD}/DerivedData/PurserAppTests"), "ours")
        self.assertIsNone(whose(20, "xctest", "n/work/other/build/DerivedData/PurserAppTests"))
        self.assertIsNone(whose(20, "xctest", f"n{BUILD}-2/DerivedData/PurserAppTests"))

    def test_what_the_check_started_is_its_own(self):
        self.assertEqual(whose(11, "swift-test"), "ours")

    def test_a_persons_app_is_not(self):
        self.assertIsNone(whose(30, "Mail"))
        self.assertIsNone(whose(99, "Mail"))

    def test_a_test_process_that_has_ended_is_unsure(self):
        self.assertEqual(whose(99, "xctest"), "unsure")


class Looks(unittest.TestCase):
    WINDOW = windows.Window(20, "xctest", 850, 664)

    def look(self, files, before=(), processes=PROCESSES, window=WINDOW):
        watch = windows.Watch(10, BUILD, list(before))
        with mock.patch.object(windows, "said", lambda name, *_: processes if name == "ps" else files):
            watch.look([window])
            watch.look([])
        return watch.report()

    def test_a_window_fails_and_is_named(self):
        status, lines = self.look(f"n{BUILD}/x")
        self.assertEqual(status, 1)
        self.assertRegex(lines[0], r"^error: xctest \(20\) had a window of 850 x 664 on a screen")

    def test_another_checkouts_window_passes(self):
        self.assertEqual(self.look("n/work/other/build/x"), (0, []))

    def test_what_was_there_before_passes(self):
        self.assertEqual(self.look(f"n{BUILD}/x", before=[self.WINDOW]), (0, []))

    def test_an_ended_process_fails_unless_another_checkout_tests_too(self):
        gone = windows.Window(99, "xctest", 480, 400)
        self.assertEqual(self.look("", window=gone)[0], 1)
        other = PROCESSES + "40 1 /usr/bin/xcodebuild -scheme Check test-without-building\n"
        status, lines = self.look("", window=gone, processes=other)
        self.assertEqual(status, 0)
        self.assertTrue(lines[0].startswith("note: "))


@unittest.skipUnless(sys.platform == "darwin", "reads the Mac's window list")
class Watching(unittest.TestCase):
    def test_it_reads_the_list_until_it_is_told_to_stop(self):
        watch = subprocess.Popen([sys.executable, str(ROOT / "scripts/lib/windows.py"), str(os.getpid()), BUILD],
                                 stdout=subprocess.PIPE, text=True)
        self.assertEqual(watch.stdout.readline(), "watching\n")
        watch.send_signal(signal.SIGTERM)
        said = watch.communicate(timeout=20)[0]
        self.assertEqual(watch.returncode, 0, said)
        self.assertIn("looked ", said)


if __name__ == "__main__":
    unittest.main()
