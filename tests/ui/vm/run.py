"""Runs built UI tests in the test machines; scripts/ui and scripts/capture call it."""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path[:0] = [str(HERE), str(HERE.parent / "server")]
import guest  # noqa: E402
import seed  # noqa: E402
import serve  # noqa: E402

BUILD = ROOT / "build"
PRODUCTS = BUILD / "DerivedData" / "Build" / "Products"
RESULTS = BUILD / "ui"
TARGET = "PurserUITests"
# Minutes in the machine. The whole suite takes about an hour.
LIMIT, SUITE_LIMIT = 30, 90
# Minutes a run of class after class keeps its place while others wait for one.
TURN = 45
# The tests that skip themselves unless the server has the household.
HOUSEHOLD = ("BillsTests/testACardPaymentAndItsStatement", "TransactionsTests/testANewRowIsSelectedAndVoided",
             "TransactionsTests/testSeveralCategoriesAtOnce")
# Times the release app: scripts/bench runs it.
BENCHMARK = "LedgerPerformanceTests"

# What a person can choose in System Settings, by its name here: how a machine is given it, before the
# app starts, and what then has to be true there.
SETTINGS = {
    name: (f"defaults write com.apple.universalaccess {key} -bool true", f"$.NSWorkspace.sharedWorkspace.{asked}")
    for name, key, asked in (
        ("contrast", "increaseContrast", "accessibilityDisplayShouldIncreaseContrast"),
        ("opaque", "reduceTransparency", "accessibilityDisplayShouldReduceTransparency"),
        ("still", "reduceMotion", "accessibilityDisplayShouldReduceMotion"),
        ("shapes", "differentiateWithoutColor", "accessibilityDisplayShouldDifferentiateWithoutColor"))
} | {"purple": ("defaults write -g AppleAccentColor -int 5",
                '$.NSUserDefaults.standardUserDefaults.integerForKey("AppleAccentColor") == 5')}


class Interrupted(BaseException):
    """Someone stopped the script; carries its exit status."""


def suite(info: dict, system: str, capturing: bool, auditing: bool, setting: str | None) -> str:
    """What the tests read as PURSER_SUITE (Support/Suite.swift)."""
    state = Path(info["state"])
    return json.dumps({
        "system": system, "link": info["link"], "publicLink": info["public_link"],
        "controlKey": info["control_key"], "email": seed.ADMIN_EMAIL, "password": seed.ADMIN_PASSWORD,
        "authorities": [(state / name).read_text() for name in ("ca.pem", "alt-ca.pem")],
        "capturing": capturing, "auditing": auditing, "setting": setting})


def test_run(environment: dict[str, str], folder: Path) -> tuple[Path, list[str]]:
    """The build's test description with the tests' environment added, and the bundles it names."""
    found = sorted(PRODUCTS.glob(f"{TARGET}_*.xctestrun"), key=lambda path: path.stat().st_mtime)
    if not found:
        raise SystemExit("the UI tests are not built: use scripts/ui or scripts/capture")
    description = plistlib.loads(found[-1].read_bytes())
    bundles: set[str] = set()
    # One entry per test target; the keys around them start with underscores.
    for target in (value for key, value in description.items() if not key.startswith("__")):
        target.setdefault("EnvironmentVariables", {}).update(environment)
        # The gallery is no test target's app, so only the list of what the tests depend on names it.
        gallery = [path for path in target["DependentProductPaths"] if path.endswith("/PurserGallery.app")]
        for path in [target["TestHostPath"], target["UITargetAppPath"], *gallery]:
            bundles.add(path.removeprefix("__TESTROOT__/"))
    folder.mkdir(parents=True, exist_ok=True)
    written = folder / f"{TARGET}.xctestrun"
    written.write_bytes(plistlib.dumps(description))
    return written, sorted(bundles)


def classes(folder: Path = HERE.parent / TARGET) -> list[str]:
    """Every class of the suite that has a test, by name."""
    found = []
    for file in folder.rglob("*.swift"):
        _, *parts = re.split(r"^(?:final )?class (?=\w)", file.read_text(), flags=re.MULTILINE)
        found += [re.match(r"\w+", part)[0] for part in parts if re.search(r"^    func test\w+\(", part, re.MULTILINE)]
    return sorted(found)


def every() -> list[str]:
    """What a run of class after class takes when none is named."""
    return [name for name in classes() if name != BENCHMARK] + list(HOUSEHOLD)


def profile_of(name: str) -> str:
    """The server a class needs, or one test of it: most take the one with the long ledger, and the
    pictures are of the household."""
    if name.startswith("Setup"):
        return "new"
    return "review" if name in HOUSEHOLD or name.partition("/")[0].endswith("CaptureTests") else "suite"


def failures(result: Path) -> tuple[int, list[str], int]:
    """How many tests ran, one line per failure, and how many of the tests were skipped."""
    done = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result),
                           "--compact"], capture_output=True, text=True)
    if done.returncode != 0:
        return 0, [f"unreadable result bundle: {done.stderr.strip()[-300:]}"], 0
    summary = json.loads(done.stdout)
    lines = [f"{f.get('testIdentifierString') or f.get('testName')}: {f.get('failureText')}"
             for f in summary.get("testFailures", [])]
    return summary.get("totalTestCount", 0), lines, summary.get("skippedTests", 0)


def unread(log: str) -> list[str]:
    """What xcodebuild's log says of a run whose result bundle came without its tests."""
    failed = re.findall(r"^\S+ error: -\[\w+\.(\w+ \w+)\] : (.*(?:\n(?! +t =|Test |\d{4}-|/).*)*)", log, re.MULTILINE)
    if failed:
        return ["the result bundle has no tests; the log says:",
                *(f"{name.replace(' ', '/')}(): {words}" for name, words in failed)]
    return ["no test ran; the log ends with:", *log.splitlines()[-15:]]


def progress(log: str) -> str:
    """How far a stopped run came, from xcodebuild's log: the test it was in, and those before it."""
    ended = dict(re.findall(r"^Test Case '-\[\w+\.(\w+ \w+)\]' (passed|failed|skipped)", log, re.MULTILINE))
    begun = re.findall(r"^Test Case '-\[\w+\.(\w+ \w+)\]' started", log, re.MULTILINE)
    if not begun:
        return "before the first test"
    place = "after" if begun[-1] in ended else "in"
    failed = [name.replace(" ", "/") for name, end in ended.items() if end == "failed"]
    return (f"{place} {begun[-1].replace(' ', '/')}; tests ended: {len(ended)}"
            + (f", failed: {', '.join(failed)}" if failed else ""))


def results(system: str, screen: str | None) -> Path:
    """Where a run leaves its results. Each captured screen has its own: a capture still reads them
    when its machine is gone, and another one may have begun by then."""
    return RESULTS / f"{f'capture-{screen}-' if screen else ''}macos-{system}"


def choose(machine: guest.Machine, setting: str) -> None:
    write, holds = SETTINGS[setting]
    # The person's session reads its settings again when it is told to.
    machine.run(f"{write}; notifyutil -p com.apple.accessibility.cache.enhance.background.contrast; "
                "killall cfprefsd universalaccessd Dock 2>/dev/null; sleep 3")
    script = f'ObjC.import("AppKit"); {holds}'
    said = machine.run(f"osascript -l JavaScript -e '{script}'").stdout.decode().strip()
    if said != "true":
        raise SystemExit(f"{machine.name} did not take the setting {setting}: {said}")


def run(system: str, info: dict, only: list[str], limit: float, screen: str | None = None,
        setting: str | None = None, one: str | None = None, auditing: bool = False) -> tuple[bool, Path]:
    """Runs the tests on one macOS version, for the pictures of `screen` if it is given. Prints one
    line, or the failures. `one` is the class that a run of class after class is at: it has a result
    folder of its own, and the caller holds the machine's place."""
    folder = RESULTS / f"{one}-macos-{system}" if one else results(system, screen)
    name = f"{system} {one}" if one else system
    with guest.alone(folder.with_suffix(".lock"), f"a macOS {name} run"):
        try:
            return run_alone(system, info, only, limit, screen is not None, folder, setting, one, auditing)
        except guest.TimeLimit as stopped:
            log = folder / "xcodebuild.log"
            text = log.read_text(errors="replace") if log.exists() else ""
            print(f"FAIL  macOS {name}: {stopped}, {progress(text)}\n"
                  f"log: {log}; --limit <minutes> gives a run more time", flush=True)
            return False, folder / "result.xcresult"


def run_alone(system: str, info: dict, only: list[str], limit: float, capturing: bool,
              folder: Path, setting: str | None = None, one: str | None = None,
              auditing: bool = False) -> tuple[bool, Path]:
    started = time.monotonic()
    shutil.rmtree(folder, ignore_errors=True)
    description, bundles = test_run({"PURSER_SUITE": suite(info, system, capturing, auditing, setting)}, folder)
    log, result = folder / "xcodebuild.log", folder / "result.xcresult"
    with guest.throwaway(system, folder / "machine.log", limit * 60, (one or "").lower(), bool(one)) as machine:
        machine.push(PRODUCTS, bundles, "/Users/admin/suite")
        machine.push(folder, [description.name], "/Users/admin/suite")
        machine.forward({8443: info["https_port"], 8444: info["public_https_port"]})
        # Says to a test what macOS saved of the app's windows.
        machine.push(HERE, ["saved_state.py"], "/Users/admin/suite")
        machine.run("nohup python3 /Users/admin/suite/saved_state.py 8445 >/tmp/saved_state.log 2>&1 &")
        if setting:
            choose(machine, setting)
        chosen = " ".join(f"'-only-testing:{TARGET}/{name}'" for name in only)
        ready = time.monotonic() - started
        with log.open("wb") as out:
            done = machine.run(
                f"cd /Users/admin/suite && xcodebuild test-without-building -xctestrun {description.name} "
                f"-destination 'platform=macOS,arch=arm64' -resultBundlePath result.xcresult "
                f"-collect-test-diagnostics never {chosen} 2>&1", check=False, stdout=out)
        if machine.run("test -e /Users/admin/suite/result.xcresult", check=False).returncode == 0:
            machine.pull("/Users/admin/suite/result.xcresult", folder)
    count, lines, skipped = failures(result) if result.exists() else (0, [], 0)
    name = f"{system} {one}" if one else system
    passed = done.returncode == 0 and count > 0 and not lines
    seconds = f"{time.monotonic() - started:.0f}s, machine ready after {ready:.0f}s"
    if passed:
        print(f"ok    macOS {name}: {count} tests{f', {skipped} skipped' if skipped else ''} ({seconds})", flush=True)
    else:
        if not lines:
            lines = unread(log.read_text(errors="replace"))
        print("\n".join([f"FAIL  macOS {name} ({seconds})", *lines,
                         f"log: {log.relative_to(ROOT)}, results: {result.relative_to(ROOT)}"]), flush=True)
    return passed, result


def stop_when_told() -> None:
    def interrupted(number, _frame):
        # Without its machine a run ends soon, and still deletes its clone.
        print("stopping the test machines", file=sys.stderr, flush=True)
        guest.stop_all()
        raise Interrupted(128 + number)

    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, interrupted)


@contextmanager
def frozen_build():
    """Keeps the build as it is now for a long run: this checkout can be built again meanwhile."""
    global PRODUCTS
    built, kept = PRODUCTS, RESULTS / f"products-{os.getpid()}"
    kept.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["cp", "-Rc", str(built), str(kept)], check=True)  # shares its blocks with the build
    PRODUCTS = kept
    try:
        yield
    finally:
        PRODUCTS = built
        shutil.rmtree(kept, ignore_errors=True)


def run_each(systems: list[str], names: list[str], profile: str | None, limit: float, machines: int) -> bool:
    """Runs every class in a new machine of its own, on up to two machines at a time, each with its
    own server. A machine's place goes to whoever waits for one after TURN minutes, between two
    classes."""
    stop_when_told()
    for needed in sorted({profile or profile_of(name) for name in names}):
        serve.Server(needed).up()  # seeds its data once, before two copies want it
    todo = deque((system, name) for system in systems for name in names)
    failed: list[str] = []

    def lane(copy: int) -> None:
        while todo and not guest.STOPPING.is_set():
            with guest.slot():
                turn = time.monotonic() + TURN * 60
                while not guest.STOPPING.is_set() and (time.monotonic() < turn or not guest.Ticket.waiting()):
                    try:
                        system, name = todo.popleft()
                    except IndexError:
                        return
                    needed = profile or profile_of(name)
                    try:
                        passed, _ = run(system, serve.Server(needed, copy).up(), [name], limit,
                                        one=name.replace("/", "-"))
                    except (Exception, SystemExit) as stopped:  # noqa: BLE001 - the next class still runs
                        print(f"FAIL  macOS {system} {name}: {stopped}", flush=True)
                        passed = False
                    if not passed:
                        failed.append(f"{system} {name}")

    with ThreadPoolExecutor() as pool:
        for job in [pool.submit(lane, copy) for copy in range(machines)]:
            job.result()
    print(f"{'FAIL' if failed else 'ok'}    each class by itself: {len(systems) * len(names) - len(failed)} passed"
          + (f", {len(failed)} failed: {', '.join(sorted(failed))}" if failed else ""), flush=True)
    return not failed


def run_all(systems: list[str], info: dict, only: list[str], limit: float,
            screen: str | None = None, setting: str | None = None, auditing: bool = False) -> dict[str, tuple[bool, Path]]:
    stop_when_told()
    with ThreadPoolExecutor() as pool:
        jobs = {system: pool.submit(run, system, info, only, limit, screen, setting, auditing=auditing) for system in systems}
        done = {}
        for system, job in jobs.items():
            try:
                done[system] = job.result()
            except SystemExit as stopped:
                print(f"FAIL  macOS {system}: {stopped}", flush=True)
                done[system] = (False, RESULTS)
        return done


def minutes(text: str) -> float:
    value = float(text)
    if not 0 < value <= 24 * 60:
        raise argparse.ArgumentTypeError("must be a number of minutes, at most a day")
    return value


def systems(choice: str) -> list[str]:
    return list(guest.SYSTEMS) if choice == "all" else [choice]


def main() -> int:
    parser = argparse.ArgumentParser(
        prog="scripts/ui", description="Runs the UI tests in the macOS test machines, never on this Mac's desktop.")
    parser.add_argument("--os", choices=[*guest.SYSTEMS, "all"], default="all", help="default: all")
    parser.add_argument("--profile", choices=serve.PROFILES,
                        help="the synthetic server's data (default: suite; with --each, what the class needs)")
    parser.add_argument("--each", action="store_true",
                        help="every class in a new machine of its own, with --limit for each class")
    parser.add_argument("--machines", type=int, choices=range(1, guest.SLOTS + 1), default=guest.SLOTS,
                        help=f"with --each: how many machines at a time (default: {guest.SLOTS})")
    parser.add_argument("--limit", type=minutes, metavar="MINUTES",
                        help="stop a run that takes longer in its machine; waiting for a machine does not count "
                             f"(default: {LIMIT}, or {SUITE_LIMIT} for every test)")
    parser.add_argument("--setting", choices=sorted(SETTINGS), help="a display setting the machine has")
    parser.add_argument("tests", nargs="*", metavar="TestClass[/testMethod]", help="default: every test")
    args = parser.parse_args()
    if args.each:
        names = args.tests or every()
        with frozen_build():
            return 0 if run_each(systems(args.os), names, args.profile, args.limit or LIMIT, args.machines) else 1
    info = serve.Server(args.profile or "suite").up()
    limit = args.limit or (LIMIT if args.tests else SUITE_LIMIT)
    done = run_all(systems(args.os), info, args.tests, limit, setting=args.setting)
    return 0 if all(passed for passed, _ in done.values()) else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Interrupted as stopped:
        sys.exit(stopped.args[0])
