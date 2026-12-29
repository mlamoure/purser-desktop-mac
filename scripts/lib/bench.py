"""Runs the performance tests in the macOS test machines and judges what they took; scripts/bench calls it.

The app marks its own work (`Timing` in PurserKit), the test says which step it is at, and both are
written down in the machine as they happen: its log forgets the first of them before a long test ends. Time spent waiting for the server is a column of its own and in no budget.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import plistlib
import re
import shutil
import statistics
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tests" / "ui" / part) for part in ("vm", "server")]
import guest  # noqa: E402
import run  # noqa: E402
import serve  # noqa: E402

PRODUCTS = ROOT / "build" / "ReleaseData" / "Build" / "Products"
RESULTS = ROOT / "build" / "ui"
ACCOUNT = "Everyday Checking"
TEST = "LedgerPerformanceTests"
# Launch has a run of its own, before the marks are written down. On macOS 27 XCTest gives a time for two
# to five of five launches; in the one run made while the machine's log was being read it gave none.
RUNS = {"launch": f"'-only-testing:PurserUITests/{TEST}/testLaunch'",
        "ledger": f"'-only-testing:PurserUITests/{TEST}' '-skip-testing:PurserUITests/{TEST}/testLaunch'"}
APP, DRIVER = "io.github.mlamoure.Purser", "io.github.mlamoure.Purser.UITests"
LIMIT = 25 * 60
TABLE = ROOT / "tests" / "ui" / "Gallery" / "Table" / "bench.py"
LAUNCH = 1000
# Megabytes. The system's own caches move by a few from one reading to the next.
GROWTH = 5
# By its path: zsh has a `log` of its own.
LOG = (f"/usr/bin/log stream --signpost --style ndjson --level info --predicate "
       f"'(subsystem == \"{APP}\" OR subsystem == \"{DRIVER}\") AND category == \"Performance\"'")


class Mark:
    """One interval or event: its name, when it began and ended in seconds, and what it says."""

    def __init__(self, name: str, begin: float, end: float, words: str = ""):
        self.name, self.begin, self.end, self.words = name, begin, end, words

    @property
    def milliseconds(self) -> float:
        return 1000 * (self.end - self.begin)


def read(text: str) -> tuple[list[Mark], list[Mark]]:
    """The app's marks and the driver's steps, in order, from `log show --style ndjson`."""
    marks, steps, open_marks = [], [], {}
    for line in text.splitlines():
        if not line.startswith("{"):
            continue
        entry = json.loads(line)
        if "signpostType" not in entry:
            continue
        name, words = entry["signpostName"], entry.get("eventMessage") or ""
        at = dt.datetime.strptime(entry["timestamp"], "%Y-%m-%d %H:%M:%S.%f%z").timestamp()
        key = (entry["processID"], name, entry["signpostID"])
        if entry["subsystem"] == DRIVER:
            steps.append(Mark(words, at, at))
        elif entry["signpostType"] == "begin":
            open_marks[key] = at
        elif entry["signpostType"] == "end" and key in open_marks:
            marks.append(Mark(name, open_marks.pop(key), at, words))
        elif entry["signpostType"] == "event":
            marks.append(Mark(name, at, at, words))
    for step, following in zip(steps, [*steps[1:], None]):
        step.end = following.begin if following else float("inf")
    return sorted(marks, key=lambda mark: mark.begin), [step for step in steps if step.name != "-"]


# What each step must do, in the order the lines are printed: the step's name in the test, its words,
# the app's marks that count, and the budget in milliseconds.
CHANGED = ("Key", "Selection", "Open", "Page")
STEPS = [
    ("open account", "open the account from the sidebar", ("Page",), 100),
    ("arrow", "arrow key to the next row", CHANGED, 100),
    ("click", "click a row", CHANGED, 100),
    ("type", "type a name to select its row", CHANGED, 100),
    ("page down", "Page Down", CHANGED, 100),
    ("end", "End and Home, rows read before", CHANGED, 100),
    ("split", "open and close a split of 50 lines", CHANGED, 100),
    ("wheel", "scroll by wheel: longest stall", ("Scroll",), 50),
    ("scroller", "scroll by scroller: longest stall", ("Scroll",), 50),
    ("keys", "scroll by held keys: longest stall", ("Scroll",), 50),
    ("live", "scroll while changes arrive: longest stall", ("Scroll",), 50),
    ("whole", "scroll through all 50,000 rows: longest stall", ("Scroll",), 50),
    ("live all", "changes arrive with all rows read: longest stall", ("Scroll",), 50),
    ("windows", "scroll with three windows: longest stall", ("Scroll",), 50),
    ("sort", "sort, after the server's answer", ("Rows",), 100),
    ("filter", "filter, after the server's answer", ("Rows",), 100),
    ("search", "search, after the server's answer", ("Rows",), 100),
    ("select all", "Select All", ("Selection",), 100),
    ("select every", "Select All with all 50,000 rows read", ("Selection",), 100),
    ("total", "its count and total, after the server's answer", ("Total",), 100),
]
# Steps whose marks are found in others.
WITHIN = {"total": ("select all", "select every")}
# Steps that say something only when the whole ledger was read before.
EVERY_ROW = ("whole", "live all", "select every")
# How many answers it takes to read the ledger, 200 rows each: with fewer, its memory says nothing.
PAGES = 240
# The most that may still arrive in the measured pass: 400 rows are far less than a megabyte.
LATE = 2


SPLIT = "Zzz Split"
# The most lines the server takes for one transaction. The table kit's benchmark opens 100.
LINES = 50


def add_split(info: dict) -> None:
    """The largest split there can be, on today's date, unless an earlier run left it."""
    token = (Path(info["state"]) / "api-token").read_text().strip()

    def ask(method: str, path: str, body: dict | None = None):
        request = urllib.request.Request(
            f"{info['web']}{path}", method=method, data=json.dumps(body).encode() if body else None,
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=60) as answer:
            return json.load(answer)

    account = next(one for one in ask("GET", "/accounts") if one["name"] == ACCOUNT)
    found = ask("GET", "/transactions?" + urllib.parse.urlencode({"account": account["id"], "q": SPLIT}))
    if found["items"]:
        return
    row = ask("POST", "/transactions", {
        "account": account["id"], "category": "expenses", "amount": f"-{LINES}.00", "payee": SPLIT,
        "date": dt.date.today().isoformat(), "status": "pending"})
    row = row.get("transaction") or row
    ask("PUT", f"/transactions/{row['id']}/split",
        {"lines": [{"category": "expenses", "amount": "-1.00"} for _ in range(LINES)]})


def took(mark: Mark) -> float:
    """Milliseconds: a scroll's longest stall, the time since the key or click, or the interval."""
    said = re.search(r"(?:longest|after) ([0-9.]+) ms", mark.words)
    return float(said.group(1)) if said else mark.milliseconds


def pages(marks: list[Mark], steps: list[Mark]) -> list[int]:
    """How many answers each pass over the ledger brought."""
    return [sum(mark.name == "Rows" and step.begin <= mark.begin < step.end for mark in marks)
            for step in steps if step.name == "whole"]


def judge(marks: list[Mark], steps: list[Mark]) -> dict[str, dict]:
    """For each step what the app took each time, and what it waited for the server."""
    found: dict[str, dict] = {}
    read_all = sum(pages(marks, steps)) >= PAGES
    for name, _, counted, _ in STEPS:
        if name in EVERY_ROW and not read_all:
            found[name] = {"app": [], "server": []}
            continue
        app, server, blind = [], [], 0
        for step in (step for step in steps if step.name in WITHIN.get(name, (name,))):
            during = [mark for mark in marks if step.begin <= mark.begin < step.end]
            waits = [mark for mark in during if mark.name == "Waiting"]
            reads = [mark for mark in during if mark.name == "Read"]
            # Making an answer into rows is the app's time, though it ends the wait.
            made = max((read.milliseconds for read in reads
                        if any(wait.begin <= read.end <= wait.end for wait in waits)), default=0.0)
            server += [wait.milliseconds - made for wait in waits]
            counting = [mark for mark in during if mark.name in counted]
            times = [took(mark) for mark in counting]
            # Without the time of its key or click a mark is only what drawing took.
            blind += sum(mark.name in CHANGED and " after " not in f" {mark.words}" for mark in counting)
            if waits and counted == ("Rows",) and times:
                times[0] += made
            app += times
        found[name] = {"app": [] if blind else app, "server": server}
    return found


def report(found: dict[str, dict]) -> bool:
    """One line for each interaction. A step that left no mark was not measured, which is a miss."""
    print(f"  {'milliseconds in the app':48}{'median':>8}{'worst':>8}{'budget':>8}{'server':>8}")
    met = True
    for name, words, _, budget in STEPS:
        times, server = found[name]["app"], found[name]["server"]
        if not times:
            print(f"  {words:48}{'-':>8}{'-':>8}{budget:8}{'':8}  NOT MEASURED")
            met = False
            continue
        missed = max(times) > budget
        print(f"  {words:48}{statistics.median(times):8.1f}{max(times):8.1f}{budget:8}"
              f"{format(statistics.median(server), '8.0f') if server else '':8}{'  MISSED' if missed else ''}")
        met = met and not missed
    return met


def metrics(folder: Path) -> list[dict]:
    """What XCTest measured itself in both runs, each with a name, a unit and its values."""
    return [metric for name in RUNS for metric in metrics_of(folder / f"{name}.xcresult")]


def metrics_of(result: Path) -> list[dict]:
    done = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "metrics", "--path", str(result)],
                          capture_output=True, text=True, check=False)
    if done.returncode != 0:
        return []
    return [metric for test in json.loads(done.stdout) for run_ in test["testRuns"] for metric in run_["metrics"]]


def launches(found: list[dict]) -> list[float]:
    """Milliseconds until a relaunched app's window took keys."""
    return [value * (1000 if metric["unitOfMeasurement"] == "s" else 1)
            for metric in found if "launch" in metric["identifier"].lower() for value in metric["measurements"]]


def growth(found: list[dict]) -> list[float]:
    """Megabytes the app grew by during the second pass over the ledger."""
    return [value / (1000 if metric["unitOfMeasurement"] == "kB" else 1) for metric in found
            if "XCTMetric_Memory" in metric["identifier"] and metric["identifier"].endswith(".physical")
            for value in metric["measurements"]]


def was_read(marks: list[Mark], steps: list[Mark]) -> bool:
    """Whether the passes over the ledger brought every page of it, and the last one next to none: rows
    that are read then for the first time are no growth."""
    passes = pages(marks, steps)
    return bool(passes) and sum(passes) >= PAGES and passes[-1] <= LATE


def build() -> None:
    """In its own folder: a release build neither waits for scripts/check nor replaces what it built."""
    script = ('source scripts/lib/kit.sh; step "project" project generate_project; '
              'step "app and tests (Release)" build-bench '
              'xcodebuild -project Purser.xcodeproj -destination "platform=macOS,arch=arm64" -scmProvider system '
              '-derivedDataPath "$build/ReleaseData" -packageCachePath "$build/PackageCache/xcode" '
              '-scheme PurserUITests -configuration Release build-for-testing')
    if subprocess.run(["bash", "-euo", "pipefail", "-c", script, "scripts/build"], cwd=ROOT).returncode != 0:
        raise SystemExit(1)


def surroundings(own: str) -> str:
    """How busy this Mac is, because it shows in every figure."""
    chip = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip()
    others = sum(machine["State"] == "running" and machine["Name"] != own for machine in json.loads(
        subprocess.run(["tart", "list", "--format", "json"], capture_output=True, text=True).stdout or "[]"))
    return f"{chip}, load {os.getloadavg()[0]:.0f}, {others} other machine{'' if others == 1 else 's'} running"


def as_people_run_it(description: Path) -> None:
    """Without the checkers that Xcode turns on in an app under test: they step in at each call of AppKit's,
    which takes time that the app does not need anywhere else. XCTest loads one of them all the same, which
    shows in about one of a hundred samples of the app's main thread."""
    wanted = plistlib.loads(description.read_bytes())
    for target in (value for key, value in wanted.items() if not key.startswith("__")):
        target["UITargetAppPerformanceAntipatternCheckerEnabled"] = False
        target["UITargetAppMainThreadCheckerEnabled"] = False
        # An app that a test launches is given the test's own environment.
        testing = target.get("TestingEnvironmentVariables", {})
        if "libMainThreadChecker" in testing.get("DYLD_INSERT_LIBRARIES", ""):
            del testing["DYLD_INSERT_LIBRARIES"]
    description.write_bytes(plistlib.dumps(wanted))


def measure(system: str, info: dict) -> tuple[bool, Path]:
    """Runs the tests in a machine; whether they passed, and the folder with the marks and results."""
    folder = RESULTS / f"bench-{system}"
    with guest.alone(RESULTS / f"bench-{system}.lock", f"a macOS {system} benchmark"):
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)
        with guest.throwaway(system, folder / "machine.log", LIMIT) as machine:
            print(f"macOS {system} on {surroundings(machine.name)}", flush=True)
            description, bundles = run.test_run({"PURSER_SUITE": run.suite(info, system, False)}, folder)
            as_people_run_it(description)
            machine.push(PRODUCTS, bundles, "/Users/admin/suite")
            machine.push(folder, [description.name], "/Users/admin/suite")
            machine.forward({8443: info["https_port"], 8444: info["public_https_port"]})
            passed = True
            for name, tests in RUNS.items():
                if name == "ledger":
                    machine.run(f"nohup {LOG} > /Users/admin/marks.ndjson 2>/dev/null < /dev/null & sleep 2")
                with (folder / f"{name}.log").open("wb") as log:
                    done = machine.run(
                        f"cd /Users/admin/suite && xcodebuild test-without-building -xctestrun {description.name} "
                        f"-destination 'platform=macOS,arch=arm64' -resultBundlePath {name}.xcresult "
                        f"-collect-test-diagnostics never {tests} 2>&1", check=False, stdout=log)
                passed = done.returncode == 0 and passed
            machine.run("sleep 2; pkill -x log", check=False)
            machine.pull("/Users/admin/marks.ndjson", folder)
            for name in RUNS:
                machine.pull(f"/Users/admin/suite/{name}.xcresult", folder)
    return passed, folder


def bench_app(systems: list[str]) -> bool:
    build()
    run.PRODUCTS = PRODUCTS
    info = serve.Server("suite").up()
    add_split(info)
    met = True
    # One machine at a time: two would share the processor and slow each other down.
    for system in systems:
        passed, folder = measure(system, info)
        if not passed:
            print(f"  a test failed: {folder.relative_to(ROOT)}/launch.log and ledger.log")
        marks, steps = read((folder / "marks.ndjson").read_text())
        met = report(judge(marks, steps)) and passed and met
        found = metrics(folder)
        met = report_metric("launch to a restored window that takes keys", launches(found), LAUNCH) and met
        grown = growth(found) if was_read(marks, steps) else []
        met = report_metric("growth in a second pass, megabytes", grown, GROWTH) and met
    return met


def report_metric(words: str, times: list[float], budget: float) -> bool:
    if not times:
        print(f"  {words:48}{'-':>8}{'-':>8}{budget:8}{'':8}  NOT MEASURED")
        return False
    met = max(times) <= budget
    print(f"  {words:48}{statistics.median(times):8.0f}{max(times):8.0f}{budget:8}{'' if met else '          MISSED'}")
    return met


def main() -> int:
    parser = argparse.ArgumentParser(prog="scripts/bench", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--os", choices=[*guest.SYSTEMS, "all"], default="all", help="default: all")
    parser.add_argument("--only", choices=["app", "table"], help="the app or the table kit alone; default: both")
    args = parser.parse_args()
    systems = list(guest.SYSTEMS) if args.os == "all" else [args.os]
    met = args.only == "table" or bench_app(systems)
    if args.only != "app":
        met = subprocess.run([sys.executable, str(TABLE), "--os", args.os], cwd=ROOT).returncode == 0 and met
    print("every budget is met" if met else "a budget is missed")
    return 0 if met else 1


if __name__ == "__main__":
    sys.exit(main())
