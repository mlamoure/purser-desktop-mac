#!/usr/bin/env python3
"""Times a table of 50,000 rows in the macOS test machines, on a Release build of the gallery.

    tests/ui/Gallery/Table/bench.py            # macOS 27 and 26
    tests/ui/Gallery/Table/bench.py --os 27
    tests/ui/Gallery/Table/bench.py --os 27 --table register   # flat, outline, paged or register

Fails when fewer than 99% of the scrolled frames took the main thread at most 16.7 ms, when two frames
were more than 50 ms apart, when a selection took more than 50 ms, or opening a split more than 100 ms. The raw times stay in build/ui/bench-<version>.json. Nothing appears on this Mac.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "tests" / "ui" / "vm"))
import guest  # noqa: E402

# Its own folder, so that a release build does not wait for a check that builds in the other.
DERIVED = ROOT / "build" / "ReleaseData"
PRODUCTS = DERIVED / "Build" / "Products" / "Release"
RESULTS = ROOT / "build" / "ui"
FRAME = 16.7
SELECTION = 50.0
STALL = 50.0
CHANGE = 100.0
# What each measured step must stay under, and for how much of it. The others are for information.
BUDGETS = {"scroll": (99, FRAME), "jump": (99, FRAME),
           "select by key": (100, SELECTION), "select a row": (100, SELECTION), "select all": (100, SELECTION),
           # What reached the screen: rows that arrive a turn later are in no step's own time.
           "scroll interval": (100, STALL), "jump interval": (100, STALL),
           "open 100 lines": (100, CHANGE), "close 100 lines": (100, CHANGE)}


def percentile(values: list[float], part: float) -> float:
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, round(part / 100 * (len(ordered) - 1)))]


def build() -> None:
    # Not common.sh's `xcode`: that one builds in the folder that scripts/check uses.
    script = ('source scripts/lib/kit.sh; step "project" project generate_project; '
              'step "build gallery (Release)" build-gallery-release '
              'xcodebuild -project Purser.xcodeproj -destination "platform=macOS,arch=arm64" -scmProvider system '
              '-derivedDataPath "$build/ReleaseData" -packageCachePath "$build/PackageCache/xcode" '
              '-scheme PurserGallery -configuration Release build')
    if subprocess.run(["bash", "-euo", "pipefail", "-c", script, "scripts/build"], cwd=ROOT).returncode != 0:
        raise SystemExit(1)


# Why the gallery did not answer: the last step it finished, and where it crashed or stands.
WHY = '''echo "last step: $(cat /tmp/bench.json.step 2>/dev/null || echo none)"
if pid=$(pgrep -x PurserGallery); then sample $pid 2 -mayDie 2>/dev/null | sed -n '/Call graph/,/Total number/p' | head -60
else echo "it is not running"; f=$(ls -t ~/Library/Logs/DiagnosticReports/PurserGallery* 2>/dev/null | head -1); [ -n "$f" ] && head -c 6000 "$f"; fi'''


def measure(system: str, table: str | None) -> dict:
    with guest.alone(RESULTS / f"bench-{system}.lock", f"a macOS {system} benchmark"), \
            guest.throwaway(system, RESULTS / f"bench-{system}.log", 20 * 60) as machine:
        machine.push(PRODUCTS, ["PurserGallery.app"], "/Users/admin/bench")
        machine.run("open -n /Users/admin/bench/PurserGallery.app --env GALLERY_TABLE=bench "
                    "--env GALLERY_BENCH=/tmp/bench.json "
                    + (f"--env GALLERY_BENCH_TABLE={table} " if table else "") + "--args -ApplePersistenceIgnoreState YES")
        deadline = time.monotonic() + (90 if table else 240)
        while machine.run("test -s /tmp/bench.json", check=False).returncode != 0:
            if time.monotonic() > deadline:
                (RESULTS / f"bench-{system}-stopped.txt").write_bytes(machine.run(WHY, check=False).stdout)
                raise SystemExit(f"macOS {system}: the benchmark did not finish in time; "
                                 f"see build/ui/bench-{system}-stopped.txt")
            time.sleep(2)
        return json.loads(machine.run("cat /tmp/bench.json").stdout)


def report(system: str, answer: dict) -> bool:
    print(f"macOS {system}, {answer['rows']:,} rows, {answer['refresh']} Hz; milliseconds of the main thread")
    print(f"  {'':24}{'median':>8}{'99%':>8}{'worst':>8}{'within':>16}")
    met = True
    for table, steps in answer["results"].items():
        for step, times in steps.items():
            line = f"  {table + ' ' + step:24}{percentile(times, 50):8.1f}{percentile(times, 99):8.1f}{max(times):8.1f}"
            if step in BUDGETS:
                share, limit = BUDGETS[step]
                within = 100 * sum(t <= limit for t in times) / len(times)
                line += f"{within:7.1f}% of {limit:g}" + ("" if within >= share else "  MISSED")
                met = met and within >= share
            print(line)
    return met


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--os", choices=[*guest.SYSTEMS, "all"], default="all", help="default: all")
    parser.add_argument("--table", choices=["flat", "outline", "paged", "register"], help="default: all")
    args = parser.parse_args()
    systems = list(guest.SYSTEMS) if args.os == "all" else [args.os]
    build()
    # One machine at a time: two would share the graphics processor and slow each other down.
    met = True
    for system in systems:
        answer = measure(system, args.table)
        (RESULTS / f"bench-{system}.json").write_text(json.dumps(answer))
        met = report(system, answer) and met
    return 0 if met else 1


if __name__ == "__main__":
    sys.exit(main())
