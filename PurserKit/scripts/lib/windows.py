"""Watches for windows that tests put on a screen.

    windows.py <process id of the check> <the checkout's build folder>

Runs beside the tests until it is told to stop (SIGTERM). Then it names the windows that the tests of
this checkout had on a screen and fails, or passes when there were none. It reads only whose a window
is and its size, for which the system asks nobody's permission.
"""

from __future__ import annotations

import ctypes
import os
import re
import signal
import subprocess
import sys
import threading
from ctypes import c_bool, c_char_p, c_double, c_int32, c_long, c_uint32, c_void_p
from typing import NamedTuple

import preferences

TEST = re.compile(r"/(xctest|swift-test|swiftpm-testing-helper|swiftpm-xctest-helper)(\s|$)")
EVERY = 0.05


class Window(NamedTuple):
    pid: int
    owner: str
    width: int
    height: int


class WindowList:
    """What CGWindowListCopyWindowInfo says is on a screen."""

    def __init__(self) -> None:
        frameworks = "/System/Library/Frameworks"
        self.graphics = ctypes.CDLL(f"{frameworks}/CoreGraphics.framework/CoreGraphics")
        self.core = ctypes.CDLL(f"{frameworks}/CoreFoundation.framework/CoreFoundation")
        for library, name, result, arguments in (
                (self.graphics, "CGWindowListCopyWindowInfo", c_void_p, [c_uint32, c_uint32]),
                (self.graphics, "CGRectMakeWithDictionaryRepresentation", c_bool, [c_void_p, c_void_p]),
                (self.core, "CFArrayGetCount", c_long, [c_void_p]),
                (self.core, "CFArrayGetValueAtIndex", c_void_p, [c_void_p, c_long]),
                (self.core, "CFDictionaryGetValue", c_void_p, [c_void_p, c_void_p]),
                (self.core, "CFNumberGetValue", c_bool, [c_void_p, c_long, c_void_p]),
                (self.core, "CFStringGetCString", c_bool, [c_void_p, c_char_p, c_long, c_uint32]),
                (self.core, "CFRelease", None, [c_void_p])):
            function = getattr(library, name)
            function.restype, function.argtypes = result, arguments
        self.pid, self.owner, self.bounds = (
            c_void_p.in_dll(self.graphics, f"kCGWindow{key}") for key in ("OwnerPID", "OwnerName", "Bounds"))

    def __call__(self) -> list[Window]:
        shown = self.graphics.CGWindowListCopyWindowInfo(1, 0)  # kCGWindowListOptionOnScreenOnly
        if not shown:
            raise OSError("the window list cannot be read")
        try:
            return [self.window(self.core.CFArrayGetValueAtIndex(shown, index))
                    for index in range(self.core.CFArrayGetCount(shown))]
        finally:
            self.core.CFRelease(shown)

    def window(self, entry: int) -> Window:
        pid, name, frame = c_int32(), ctypes.create_string_buffer(256), (c_double * 4)()
        self.core.CFNumberGetValue(self.core.CFDictionaryGetValue(entry, self.pid), 3, ctypes.byref(pid))
        owner = self.core.CFDictionaryGetValue(entry, self.owner)
        if owner:
            self.core.CFStringGetCString(owner, name, len(name), 0x08000100)  # UTF-8
        self.graphics.CGRectMakeWithDictionaryRepresentation(
            self.core.CFDictionaryGetValue(entry, self.bounds), frame)
        return Window(pid.value, name.value.decode(errors="replace"), round(frame[2]), round(frame[3]))


def whose(pid: int, owner: str, processes: str, files: str, check: int, build: str) -> str | None:
    """"ours", "unsure", or None for a process that is no test of this checkout.

    `processes`: ps -axo pid=,ppid=,command=. `files`: what the process has open. The app tests'
    `xctest` is no child of the check and its command does not say whose it is; the bundle it has
    loaded does."""
    parents, command = {}, None
    for line in processes.splitlines():
        number, parent, words = (*line.split(None, 2), "")[:3]
        parents[int(number)] = int(parent)
        if int(number) == pid:
            command = words
    if command is None:
        # It ended before it could be asked.
        return "unsure" if TEST.search(f"/{owner} ") else None
    if build + "/" in command or build + "/" in files:
        return "ours"
    while pid in parents and pid != check:
        pid = parents[pid]
    return "ours" if pid == check else None


def said(*command: str) -> str:
    return subprocess.run(command, capture_output=True, text=True, errors="replace").stdout


class Watch:
    def __init__(self, check: int, build: str, before: list[Window]):
        self.check, self.build = check, build
        # What was there before the tests began is none of theirs.
        self.owners: dict[int, str | None] = {window.pid: None for window in before}
        self.seen: dict[Window, str] = {}

    def look(self, windows: list[Window]) -> None:
        new = {window.pid: window.owner for window in windows if window.pid not in self.owners}
        if new:
            processes = said("ps", "-axo", "pid=,ppid=,command=")
            for pid, owner in new.items():
                files = said("lsof", "-a", "-p", str(pid), "-d", "txt", "-Fn") if owner == "xctest" else ""
                found = whose(pid, owner, processes, files, self.check, self.build)
                if found == "unsure" and preferences.others_test(processes, self.check):
                    found = "another's"
                self.owners[pid] = found
        for window in windows:
            if (owner := self.owners[window.pid]) is not None:
                self.seen[window] = owner

    def report(self) -> tuple[int, list[str]]:
        lines, status = [], 0
        for window, owner in self.seen.items():
            words = f"{window.owner} ({window.pid}) had a window of {window.width} x {window.height} on a screen"
            if owner == "another's":
                lines.append(f"note: {words}; another checkout's tests ran too")
            else:
                status = 1
                lines.append(f"error: {words}: tests must keep their windows off it")
        return status, lines


def main() -> int:
    windows = WindowList()
    told = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: told.set())
    watch = Watch(int(sys.argv[1]), os.path.realpath(sys.argv[2]), windows())
    print("watching", flush=True)
    parent, looks = os.getppid(), 0
    while not told.wait(EVERY):
        watch.look(windows())
        looks += 1
        if os.getppid() != parent:
            return 1  # the check was killed; nobody asks any more
    status, lines = watch.report()
    print("\n".join([*lines, f"looked {looks} times"]))
    return status


if __name__ == "__main__":
    sys.exit(main())
