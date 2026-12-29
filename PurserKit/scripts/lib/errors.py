"""Prints the errors in a build or test log, and nothing else.

    errors.py [--all] <log> <repository root>

One line per error with its file and line, at most LIMIT lines, or with --all every one. A log without a recognisable error
prints its last lines instead, so a failure is never silent.
"""

import re
import sys

LIMIT = 60
# The compiler colours what it says about code inside a macro, also in a log.
COLOUR = re.compile(r"\x1b\[[0-9;]*m")
TAIL = 20

PATTERNS = [
    # Compiler, swift format and XCTest: path:line[:column]: error: message
    re.compile(r"^\S.*?:\d+(:\d+)?: (fatal )?error: "),
    # Swift Testing: ✘ Test name() recorded an issue at File.swift:1:2: message
    re.compile(r"recorded an issue\b.* at \S+:\d+"),
    re.compile(r"^\S.*: Fatal error: "),
    # Tools without a source position: the linker, xcodebuild, SwiftPM, XcodeGen
    re.compile(r"^(\S+: )?(fatal )?error: ", re.IGNORECASE),
    re.compile(r"^(ld: |Undefined symbols|duplicate symbol|\s+\".*\", referenced from:)"),
    re.compile(r"^(Spec validation error|Parsing project spec failed)"),
]


def errors(text: str, root: str) -> list[str]:
    found: dict[str, None] = {}
    for raw in COLOUR.sub("", text).splitlines():
        line = raw.rstrip().replace(root.rstrip("/") + "/", "")
        if any(pattern.search(line) for pattern in PATTERNS):
            found.setdefault(line)
    return list(found)


def report(text: str, root: str, limit: int | None = LIMIT) -> list[str]:
    lines = errors(text, root)
    if not lines:
        tail = [line for line in text.splitlines() if line.strip()][-TAIL:]
        return ["no error line recognised; the log ends with:", *tail]
    if limit and len(lines) > limit:
        hidden = len(lines) - limit + 1
        lines = [*lines[: limit - 1], f"… and {hidden} more in the log"]
    return lines


if __name__ == "__main__":
    arguments = [argument for argument in sys.argv[1:] if argument != "--all"]
    limit = None if "--all" in sys.argv else LIMIT
    with open(arguments[0], encoding="utf-8", errors="replace") as log:
        print("\n".join(report(log.read(), arguments[1], limit)))
