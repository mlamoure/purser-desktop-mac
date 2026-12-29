"""Watches for preference files that tests leave in ~/Library/Preferences.

    preferences.py <process id of the check>

Runs beside the tests until it is told to stop (SIGTERM). Then it names the files the tests wrote
and fails, or passes when there are none. The folder belongs to everything the person runs: a file
that came while the tests of another checkout ran too may be theirs, so it is named but does not
fail this check. Deletes nothing.
"""

from __future__ import annotations

import os
import re
import signal
import subprocess
import sys
import threading
from pathlib import Path

UUID = r"[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}"
OURS = re.compile(
    rf"(PurserKitTests\.|io\.github\.mlamoure\.Purser\.tests\.|[a-z-]+-)?{UUID}\.plist|[a-z-]+-test\.plist")
# Not `xctest`: it does not say whose it is, and the xcodebuild that started it runs as long.
TESTS = re.compile(r"/(swift-test|swiftpm-testing-helper)(\s|$)|/xcodebuild\s(.*\s)?test(-without-building)?(\s|$)")
SHOWN = 20


def files(folder: Path) -> dict[str, int]:
    """The files that look like a test's, and when each was written."""
    found = {}
    with os.scandir(folder) as entries:
        for entry in entries:
            if OURS.fullmatch(entry.name):
                try:
                    found[entry.name] = entry.stat().st_mtime_ns
                except FileNotFoundError:
                    pass
    return found


def others_test(processes: str, check: int) -> bool:
    """Whether tests run that this check did not start. `processes`: ps -axo pid=,ppid=,command="""
    parents, testing = {}, []
    for line in processes.splitlines():
        pid, parent, command = (*line.split(None, 2), "")[:3]
        parents[int(pid)] = int(parent)
        if TESTS.search(command):
            testing.append(int(pid))

    def is_own(pid: int) -> bool:
        while pid in parents and pid != check:
            pid = parents[pid]
        return pid == check

    return not all(is_own(pid) for pid in testing)


class Watch:
    def __init__(self, before: dict[str, int]):
        self.seen = before
        self.others_ran = False
        self.left: set[str] = set()
        self.unsure: set[str] = set()

    def look(self, now: dict[str, int], others_run: bool) -> None:
        changed = {name for name, written in now.items() if self.seen.get(name) != written}
        # Also those that have ended since the last look.
        (self.unsure if others_run or self.others_ran else self.left).update(changed)
        self.seen, self.others_ran = now, others_run

    def report(self) -> tuple[int, list[str]]:
        """What is still there."""
        left = sorted(self.left & self.seen.keys())
        unsure = sorted((self.unsure - self.left) & self.seen.keys())
        lines = [f"error: the tests left ~/Library/Preferences/{name}: use MemoryDefaults()" for name in left]
        if unsure:
            more = f" and {len(unsure) - SHOWN} more" if len(unsure) > SHOWN else ""
            lines.append(f"note: {len(unsure)} preference files came while another checkout's tests ran too: "
                         + ", ".join(unsure[:SHOWN]) + more)
        return (1 if left else 0), lines


def main() -> int:
    check = int(sys.argv[1])
    folder = Path.home() / "Library" / "Preferences"
    told = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: told.set())
    watch = Watch(files(folder))
    print("watching", flush=True)
    parent = os.getppid()
    while True:
        ended = told.wait(1)
        # The files first: what wrote them is then still in the list of processes.
        now = files(folder)
        processes = subprocess.run(["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True,
                                   errors="replace").stdout
        watch.look(now, others_test(processes, check))
        if ended:
            break
        if os.getppid() != parent:
            return 1  # the check was killed; nobody asks any more
    status, lines = watch.report()
    print("\n".join(lines))
    return status


if __name__ == "__main__":
    sys.exit(main())
