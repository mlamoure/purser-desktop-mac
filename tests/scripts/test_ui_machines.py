"""Tests that a UI test run ends, at its time limit and when it is stopped while it waits, and that
runs get a machine in the order they came. The machines are stand-ins for `tart` and `ssh`; the run is
a program of its own, as scripts/ui is."""

import fcntl
import os
import select
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
VM = Path(__file__).resolve().parents[1] / "ui" / "vm"
sys.path.insert(0, str(VM))

import run  # noqa: E402

TART = r"""#!/bin/sh
echo "$*" >>"$FAKE/tart.log"
case "$1" in
  list) echo '[{"Name": "purser-ui-27"}]' ;;
  ip) echo 127.0.0.1 ;;
  run) echo $$ >"$FAKE/machine"; exec sleep 300 ;;
  stop) [ -e "$FAKE/machine" ] && kill "$(cat "$FAKE/machine")" 2>/dev/null; rm -f "$FAKE/machine" ;;
esac
"""
# Everything works in the machine but the tests, which hang in the second one until it is gone.
SSH = r"""#!/bin/sh
case "$*" in
  *-N*) exec sleep 300 ;;
  *xcodebuild*)
    echo "Test Case '-[PurserUITests.BillsTests testOne]' started."
    echo "Test Case '-[PurserUITests.BillsTests testOne]' passed (1.0 seconds)."
    echo "Test Case '-[PurserUITests.BillsTests testTwo]' started."
    while [ -e "$FAKE/machine" ]; do sleep 0.1; done; exit 255 ;;
  *) cat >/dev/null; [ -e "$FAKE/machine" ] ;;
esac
"""
PROGRAM = """
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import run
run.RESULTS = Path(sys.argv[2]) / "results"
run.PRODUCTS = Path(sys.argv[2])
def built(environment, folder):
    folder.mkdir(parents=True)
    (folder / "x.xctestrun").touch()
    return folder / "x.xctestrun", ["tart"]
run.test_run = built
run.suite = lambda *_: ""
info = {"https_port": 1, "public_https_port": 2}
try:
    done = run.run_all(["27"], info, ["BillsTests"], float(sys.argv[3]))
    sys.exit(0 if done["27"][0] else 1)
except run.Interrupted as stopped:
    sys.exit(stopped.args[0])
"""


# Two classes that pass and one whose machine never starts its tests, each in a machine of its own.
EACH = """
import sys, time
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import run
run.RESULTS = Path(sys.argv[2]) / "results"
def alone(system, info, only, limit, capturing, folder, setting, one, auditing):
    with run.guest.throwaway(system, folder / "machine.log", 60, one.lower(), True):
        time.sleep(4)  # the other lane looks for its place every two seconds
        print(only, info, flush=True)
        return only != ["Broken"], folder
run.run_alone = alone
class Server:
    def __init__(self, profile, copy=0): self.name = f"{profile} {copy}"
    def up(self): return self.name
run.serve.Server = Server
sys.exit(0 if run.run_each(["27"], ["A", "Broken", "SetupTests"], None, 1, 2) else 1)
"""


# Takes a place, says so, and gives it back when it is told to.
PLACE = """
import sys
sys.path.insert(0, sys.argv[1])
import guest
guest.wait_a_little = lambda: guest.STOPPING.wait(0.05)
with guest.slot(say=lambda text: print(text, flush=True)):
    print("has a place", flush=True)
    sys.stdin.readline()
"""


class Queue(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def start(self) -> subprocess.Popen:
        """Another run, which has said its first line: each has come before the next one starts."""
        running = subprocess.Popen(
            [sys.executable, "-c", PLACE, str(VM)], env={**os.environ, "TMPDIR": str(self.folder)},
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(running.communicate)
        self.addCleanup(running.kill)
        running.said = running.stdout.readline().strip()
        return running

    def end(self, running: subprocess.Popen) -> None:
        running.stdin.write("\n")
        running.stdin.flush()
        self.assertEqual(running.wait(20), 0)

    def test_runs_get_a_place_in_the_order_they_came(self):
        first, second, *waiting = [self.start() for _ in range(6)]
        self.assertEqual([first.said, second.said], ["has a place"] * 2)
        self.assertEqual([each.said for each in waiting], [
            "waiting: both test machines are taken; this run is next",
            "waiting: both test machines are taken; 1 run is ahead",
            "waiting: both test machines are taken; 2 runs are ahead",
            "waiting: both test machines are taken; 3 runs are ahead"])
        holding = [first, second]
        for number, following in enumerate(waiting):
            self.end(holding.pop(0))
            self.assertEqual(following.stdout.readline().strip(), "has a place")
            # Nobody behind it has said anything since it came.
            behind = [each.stdout for each in waiting[number + 1:]]
            self.assertEqual(select.select(behind, [], [], 0.3)[0], [])
            holding.append(following)

    def test_a_run_that_was_killed_holds_nobody_up(self):
        first, _, killed, last = [self.start() for _ in range(4)]
        self.assertEqual(last.said, "waiting: both test machines are taken; 1 run is ahead")
        killed.kill()
        killed.wait()
        self.end(first)
        self.assertEqual(last.stdout.readline().strip(), "has a place")
        self.assertEqual([path.name for path in (self.folder / "purser-ui-queue").iterdir()], ["lock"])


class Runs(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        for name, text in (("tart", TART), ("ssh", SSH)):
            (self.folder / name).write_text(text)
            (self.folder / name).chmod(0o755)

    def start(self, minutes: float) -> subprocess.Popen:
        # TMPDIR also holds the locks of the Mac's two places: these runs take none of the real ones.
        environment = {**os.environ, "FAKE": str(self.folder), "TMPDIR": str(self.folder),
                       "PATH": f"{self.folder}:{os.environ['PATH']}"}
        running = subprocess.Popen(
            [sys.executable, "-c", PROGRAM, str(VM), str(self.folder), str(minutes)], env=environment,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.addCleanup(running.kill)
        return running

    def tart(self) -> list[str]:
        log = self.folder / "tart.log"
        return log.read_text().splitlines() if log.exists() else []

    def test_a_run_that_hangs_stops_at_its_limit_and_names_its_test(self):
        started = time.monotonic()
        running = self.start(3 / 60)
        said, wrong = running.communicate(timeout=60)
        self.assertEqual(running.returncode, 1, wrong)
        self.assertLess(time.monotonic() - started, 40)
        self.assertRegex(said, r"FAIL  macOS 27: stopped after 0\.05 minutes, in BillsTests/testTwo; tests ended: 1\n")
        self.assertIn(f"delete purser-ui-27-run-{running.pid}", self.tart())
        # Its place is free again.
        for number in range(2):
            with open(self.folder / f"purser-ui-machine-{number}.lock", "w") as place:
                fcntl.flock(place, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_each_class_has_a_machine_of_its_own_two_at_a_time(self):
        (self.folder / "tart").write_text(TART.replace("$FAKE/machine", "$FAKE/$(eval echo \\${$#}).pid"))
        (self.folder / "ssh").write_text("#!/bin/sh\nexit 0\n")
        environment = {**os.environ, "FAKE": str(self.folder), "TMPDIR": str(self.folder),
                       "PATH": f"{self.folder}:{os.environ['PATH']}"}
        done = subprocess.run([sys.executable, "-c", EACH, str(VM), str(self.folder)], env=environment,
                              capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 1, done.stderr)
        self.assertIn("each class by itself: 2 passed, 1 failed: 27 Broken", done.stdout)
        # Two that run at once have a server each, and the setup tests a new one.
        self.assertRegex(done.stdout, r"\['A'\] suite \d\n")
        self.assertRegex(done.stdout, r"\['SetupTests'\] new \d\n")
        self.assertEqual({line.split()[-1] for line in done.stdout.splitlines()[:2]}, {"0", "1"})
        clones = [line.split()[-1].partition("-run-")[0] for line in self.tart() if line.startswith("clone")]
        self.assertEqual(sorted(clones), ["purser-ui-27-a", "purser-ui-27-broken", "purser-ui-27-setuptests"])
        self.assertEqual(len([line for line in self.tart() if line.startswith("delete")]), 3)

    def stops_while_it_waits(self, *held: str) -> None:
        places = []
        for name in held:
            (self.folder / name).parent.mkdir(exist_ok=True)
            places.append(open(self.folder / name, "w"))
            self.addCleanup(places[-1].close)
            fcntl.flock(places[-1], fcntl.LOCK_EX)
        running = self.start(30)
        self.assertIn("waiting: ", running.stderr.readline())
        running.send_signal(signal.SIGTERM)
        running.communicate(timeout=20)
        self.assertEqual(running.returncode, 128 + signal.SIGTERM)
        self.assertEqual([line for line in self.tart() if line.startswith(("clone", "run"))], [])

    def test_a_run_that_waits_for_a_machine_stops_when_told(self):
        self.stops_while_it_waits("purser-ui-machine-0.lock", "purser-ui-machine-1.lock")

    def test_a_run_that_waits_for_another_of_its_checkout_stops_when_told(self):
        self.stops_while_it_waits("results/macos-27.lock")


class Classes(unittest.TestCase):
    def test_every_class_with_a_test_is_found_and_no_base_class(self):
        found = run.classes()
        self.assertIn("ShellTests", found)
        self.assertIn("PerformanceTests", found)  # in a file with another name
        self.assertNotIn("PurserUITestCase", found)

    def test_what_a_class_needs(self):
        found = run.every()
        self.assertNotIn(run.BENCHMARK, found)
        self.assertIn(run.BENCHMARK, run.classes())
        for name in run.HOUSEHOLD:
            name, _, test = name.partition("/")
            files = [file.read_text() for file in (run.HERE.parent / run.TARGET).rglob(f"{name}.swift")]
            self.assertTrue(any(f"func {test}()" in text for text in files), test)
        self.assertEqual({name: run.profile_of(name) for name in (
            "ShellTests", "BillsTests", *run.HOUSEHOLD[:1], "AccountCaptureTests", "AccountCaptureTests/testCard",
            "SetupTests", "SetupCaptureTests")}, {
                "ShellTests": "suite", "BillsTests": "suite", run.HOUSEHOLD[0]: "review",
                "AccountCaptureTests": "review", "AccountCaptureTests/testCard": "review", "SetupTests": "new",
                "SetupCaptureTests": "new"})


class Progress(unittest.TestCase):
    def test_before_the_first_test(self):
        self.assertEqual(run.progress("Testing started\n"), "before the first test")

    def test_between_two_tests_with_a_failure(self):
        log = ("Test Case '-[PurserUITests.A testX]' started.\n"
               "Test Case '-[PurserUITests.A testX]' failed (2.0 seconds).\n")
        self.assertEqual(run.progress(log), "after A/testX; tests ended: 1, failed: A/testX")

    def test_failures_come_from_the_log_when_the_result_has_none(self) -> None:
        log = ("    t =     1.00s Find\n"
               "/a/Audit.swift:18: error: -[UITests.A testX] : failed - a: 2 findings\nno name\nno words\n"
               "    t =     2.00s Tear Down\n")
        self.assertEqual(run.unread(log), ["the result bundle has no tests; the log says:",
                                           "A/testX(): failed - a: 2 findings\nno name\nno words"])
        self.assertEqual(run.unread("one\ntwo\n"), ["no test ran; the log ends with:", "one", "two"])


if __name__ == "__main__":
    unittest.main()
