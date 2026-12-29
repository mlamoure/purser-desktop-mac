"""Checks that network connections are made in one file only.

    check_sessions.py               # this package: only ServerConnection.swift may connect
    check_sessions.py <folder>...   # an app that uses it, from its root: nothing may

App Transport Security is off for the apps, so the system no longer stops a connection that skips
the certificate check or uses plain HTTP. ServerConnection.swift is where both are enforced, and
the only file that may make a connection.

Any mention counts, because Swift can make a session without repeating the type's name. Two files
are handed a session or a connection by the system and may name it for that (HANDED_IN).

An initialiser with `contentsOf:` or `url:` loads a web address as readily as a file. Where it is a
file, write MARKER at the end of the line, so that reviewers can find each one.

This reads text, not types. It catches slips, not someone who means to get past it.
"""

import re
import sys
from pathlib import Path

SOURCES = Path("Sources")
KIT = SOURCES / "PurserKit"
ONLY = KIT / "Connect/ServerConnection.swift"
MARKER = "// local file"

# What the system hands to these files, and nothing more.
HANDED_IN = {
    KIT / "Connect/TrustEvaluator.swift": re.compile(
        r"\w\s*:\s*URLSession(?:Task)?(?=\s*[,)])"
        r"|\bURLSession(?:Task)?Delegate\b"
        r"|\bURLSession\.AuthChallengeDisposition\b"
    ),
    KIT / "Auth/LoopbackListener.swift": re.compile(r"\w\s*:\s*NWConnection(?=\s*[,)])"),
}

CONNECTS = re.compile(
    r"\b(?:URLSession|NSURLSession|NSURLConnection|OpenAPIURLSession)\w*"
    r"|\b(?:NWConnection|NetworkConnection)\w*"
    r"|\b(?:CFReadStream|CFWriteStream|CFStreamCreate|CFSocket)\w*|\bgetStreamsToHost\b"
    r"|\bWKWebView\w*|\bimport\s+WebKit\b"
    # These load an address by themselves.
    r"|\b(?:AsyncImage|AVPlayer|AVPlayerItem|AVQueuePlayer|AVURLAsset)\b|\(\s*html:"
    # The bytes and lines of a URL. `lines` alone is a common name in a finance app.
    r"|\.resourceBytes\b"
    r"|\b(?:\w*(?:url|URL|Url|address|Address)|URL\([^\n]*\)[!?]?)\.lines\b"
    r"|\bfor\s+(?:try\s+)?await\b[^\n]*\.lines\b"
)
LOADS = re.compile(
    r"(?:\b[A-Z]\w*|\.init)\(\s*(?:contentsOf|byReferencing):"
    r"|(?:\b(?!(?:URLRequest|URLComponents)\()[A-Z]\w*|\.init)\(\s*url:"
    r"|\bCG\w+WithURL\b"
)
COMMENT = re.compile(r"^[ \t]*//.*$", re.MULTILINE)


def problems(path: Path, text: str) -> list[str]:
    # The same length, so that every place keeps its line.
    def blank(match: re.Match) -> str:
        return " " * len(match.group())

    code = COMMENT.sub(blank, text)
    if path in HANDED_IN:
        code = HANDED_IN[path].sub(blank, code)
    lines = code.splitlines()
    found: dict[int, str] = {}
    for match in CONNECTS.finditer(code):
        line = code.count("\n", 0, match.start())
        found.setdefault(line, f"{match.group()} outside {ONLY.name}, the only file that may connect")
    for match in LOADS.finditer(code):
        first, last = (code.count("\n", 0, place) for place in match.span())
        if any(line.rstrip().endswith(MARKER) for line in lines[first : last + 1]):
            continue
        name = " ".join(match.group().split())
        found.setdefault(first, f"{name} may load a web address; if it is a file, end with {MARKER}")
    return [f"{path}:{line + 1}: error: {problem}" for line, problem in sorted(found.items())]


def check(root: Path, folders: list[Path] | None = None) -> list[str]:
    """Without folders, the package at `root`; with them, those of an app there."""
    # A renamed file must not leave the rule without its exception, or the check without files.
    if folders is None and not (root / ONLY).is_file():
        return [f"{ONLY}:1: error: not found; scripts/lib/check_sessions.py names it"]
    allowed = ONLY if folders is None else None
    files = []
    for folder in [SOURCES] if folders is None else folders:
        found = sorted((root / folder).rglob("*.swift"))
        if not found:
            return [f"{folder}:1: error: no Swift file to check"]
        files += found
    return [
        problem
        for file in files
        if file.relative_to(root) != allowed
        for problem in problems(file.relative_to(root), file.read_text(encoding="utf-8"))
    ]


if __name__ == "__main__":
    found = check(Path(), [Path(folder) for folder in sys.argv[1:]] or None)
    print("\n".join(found))
    sys.exit(1 if found else 0)
