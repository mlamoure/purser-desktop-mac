"""Checks that no text a person reads uses a word that was retired.

    check_words.py [<folder or file>...]   # Sources/PurserKit when none is named

One word for one thing (server #1632): "match" when something recorded in Purser meets its bank
transaction, and "bank transaction" for what the bank sent. "Merge" and "bank row" are no longer
shown. The API's names (`/merges`, `merge_id`) and names in code stay; nobody reads them.

Read are the string literals of Swift files, the text and the attributes of HTML pages, Markdown,
and the values of the synthetic server's JSON answers. Literals joined with `+` are one text, since
a sentence is often split over lines.
"""

import json
import re
import sys
from collections.abc import Iterator
from html.parser import HTMLParser
from pathlib import Path

DEFAULT = "Sources/PurserKit"

# What the system itself calls joining windows into tabs.
SYSTEM = {"Merge All Windows"}

BANK_ROW = re.compile(r"\b(?:bank(?:['’]?s)?|feed)(?: own)?[ -](?:sync )?rows?\b", re.IGNORECASE)
MERGE = re.compile(r"\b(?:un)?merg(?:e|es|ed|ing)\b", re.IGNORECASE)

# "merge", "merges": the two forms of a counted word, which are lower-case names by themselves.
COUNTED = re.compile(r'"((?:un)?merge)",\s*"(?:un)?merges"')


def retired(text: str) -> bool:
    if text in SYSTEM:
        return False
    # A name ("merge-rule", "/merges/{id}") has no space and no capital, so it is not a text.
    shown = " " in text or text[:1].isupper()
    return bool(BANK_ROW.search(text) or (shown and MERGE.search(text)))


def _literal(code: str, at: int) -> tuple[str, int, list[str]]:
    """The literal that opens at `at` (its first `#` or quote): its text, where it ends, and the
    code of its interpolations, each of which stands in the text as `…`."""
    hashes = 0
    while code[at] == "#":
        hashes, at = hashes + 1, at + 1
    quote = '"""' if code.startswith('"""', at) else '"'
    at += len(quote)
    close, escape = quote + "#" * hashes, "\\" + "#" * hashes
    text, inside = [], []
    while at < len(code) and not code.startswith(close, at):
        if not code.startswith(escape, at):
            text.append(code[at])
            at += 1
            continue
        at += len(escape)
        if code[at : at + 1] == "(":
            end = _closing(code, at)
            inside.append(code[at + 1 : end - 1])
            text.append("…")
            at = end
        elif code[at : at + 1] == "u":
            end = code.index("}", at) + 1
            text.append(chr(int(code[at + 2 : end - 1], 16)))
            at = end
        else:
            text.append({"n": " ", "t": " ", "r": " ", "\n": ""}.get(code[at], code[at]))
            at += 1
    return "".join(text), at + len(close), inside


def _closing(code: str, at: int) -> int:
    """Where the bracket that opens at `at` has closed."""
    depth = 0
    while at < len(code):
        if OPENS.match(code, at):
            at = _literal(code, at)[1]
            continue
        depth += {"(": 1, ")": -1}.get(code[at], 0)
        at += 1
        if depth == 0:
            break
    return at


OPENS = re.compile(r'#*"')
COMMENT = re.compile(r"//[^\n]*")
JOIN = re.compile(r"(?:\s|//[^\n]*\n)*\+(?:\s|//[^\n]*\n)*(?=#*\")")


def swift_texts(code: str) -> Iterator[tuple[int, str]]:
    """Each text of a Swift source with its line, comments and code left out."""
    at = 0
    while at < len(code):
        if comment := COMMENT.match(code, at):
            at = comment.end()
        elif code.startswith("/*", at):
            depth, at = 1, at + 2
            while depth and at < len(code):
                mark = code[at : at + 2]
                depth += {"/*": 1, "*/": -1}.get(mark, 0)
                at += 2 if mark in ("/*", "*/") else 1
        elif OPENS.match(code, at):
            line = code.count("\n", 0, at) + 1
            text, at, inside = _literal(code, at)
            while joined := JOIN.match(code, at):
                more, at, others = _literal(code, joined.end())
                text += more
                inside += others
            yield line, " ".join(text.split())
            for part in inside:
                for below, words in swift_texts(part):
                    yield line + below - 1, words
        else:
            at += 1


class _Page(HTMLParser):
    BLOCKS = {"p", "li", "h1", "h2", "h3", "title", "td", "th", "dt", "dd", "nav", "body", "head"}

    def __init__(self) -> None:
        super().__init__()
        self.found: list[tuple[int, str]] = []
        self.text = ""
        self.line = 1

    def end_text(self) -> None:
        if words := " ".join(self.text.split()):
            self.found.append((self.line, words))
        self.text = ""

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag in self.BLOCKS:
            self.end_text()
        self.found += [(self.getpos()[0], value) for _, value in attrs if value]

    def handle_endtag(self, tag: str) -> None:
        if tag in self.BLOCKS:
            self.end_text()

    def handle_data(self, data: str) -> None:
        if not self.text.strip():
            self.line = self.getpos()[0]
        self.text += data


def html_texts(page: str) -> list[tuple[int, str]]:
    reader = _Page()
    reader.feed(page)
    reader.close()
    reader.end_text()
    return reader.found


def markdown_texts(page: str) -> list[tuple[int, str]]:
    return [(number, line.strip()) for number, line in enumerate(page.splitlines(), 1)]


def json_texts(answers: str) -> Iterator[tuple[int, str]]:
    """The values, not the names of members. Only a retired one is looked up for the line that first
    has it: an answer has tens of thousands of values, often on one long line."""

    def values(value: object) -> Iterator[str]:
        if isinstance(value, str):
            yield value
        elif isinstance(value, dict):
            for member in value.values():
                yield from values(member)
        elif isinstance(value, list):
            for member in value:
                yield from values(member)

    for text in values(json.loads(answers)):
        place = answers.find(json.dumps(text, ensure_ascii=False)) if retired(text) else 0
        yield answers.count("\n", 0, max(place, 0)) + 1, text


READERS = {".swift": swift_texts, ".html": html_texts, ".md": markdown_texts, ".json": json_texts}


def problems(path: Path, content: str) -> list[str]:
    found = [(line, text) for line, text in READERS[path.suffix](content) if retired(text)]
    if path.suffix == ".swift":
        found += [
            (content.count("\n", 0, pair.start()) + 1, pair[1])
            for pair in COUNTED.finditer(content)
        ]
    return [f'{path}:{line}: error: a retired word is shown: "{text}"' for line, text in found]


def check(root: Path, places: list[Path]) -> list[str]:
    found = []
    for place in places:
        whole = root / place
        files = [whole] if whole.is_file() else sorted(whole.rglob("*"))
        files = [file for file in files if file.is_file() and file.suffix in READERS]
        # A renamed folder must not leave the check without files.
        if not files:
            return [f"{place}:1: error: no text to check"]
        for file in files:
            found += problems(file.relative_to(root), file.read_text(encoding="utf-8"))
    return found


if __name__ == "__main__":
    found = check(Path(), [Path(place) for place in sys.argv[1:] or [DEFAULT]])
    print("\n".join(found))
    sys.exit(1 if found else 0)
