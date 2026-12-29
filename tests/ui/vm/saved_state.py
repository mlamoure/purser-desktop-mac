"""Says all that macOS saved for the app's windows, as text, and forgets it when it is asked to;
run.py starts it in the test machine.

The tests cannot read it themselves: they run in a sandbox, and the files are encrypted with a key
that lies beside them. It answers each connection to its port with everything it can find, in plain
text, one line per value: names, keys, and what is packed in JSON, property lists and base 64.

A connection to the port after it makes the app as it is on a new Mac, but for its Keychain: no saved
windows and no preferences. Every class of tests begins so (PurserUITestCase).
"""

from __future__ import annotations

import base64
import binascii
import json
import plistlib
import re
import shutil
import socketserver
import subprocess
import sys
import threading
from pathlib import Path

MAGIC = b"NSCR1000"
APP = "io.github.mlamoure.Purser"


def values(thing):
    """Every text in it, however deep."""
    if isinstance(thing, dict):
        for key, value in thing.items():
            yield str(key)
            yield from values(value)
    elif isinstance(thing, (list, tuple, set)):
        for value in thing:
            yield from values(value)
    elif isinstance(thing, (bytes, bytearray)):
        yield from unpacked(bytes(thing))
    elif isinstance(thing, str):
        yield thing
        packed = None
        if len(thing) > 7 and len(thing) % 4 == 0:
            try:
                packed = base64.b64decode(thing, validate=True)
            except (binascii.Error, ValueError):
                pass
        if packed:
            yield from unpacked(packed)
    elif not isinstance(thing, plistlib.UID):
        yield str(thing)


def unpacked(data: bytes):
    """What some bytes say: a property list, JSON, or any run of letters in them."""
    start = data.find(b"bplist00")
    # Encryption filled the last block up, and a property list is read from its end.
    for end in range(len(data), max(start, len(data) - 32), -1) if start >= 0 else ():
        try:
            thing = plistlib.loads(data[start:end])
        except Exception:  # noqa: BLE001 - whatever it is, its letters follow
            continue
        yield from values(thing)
        return
    try:
        thing = json.loads(data)
    except ValueError:
        thing = None
    if isinstance(thing, (dict, list)):
        yield from values(thing)
        return
    yield from re.findall(r"[\w$€£.,:;@/+\- ]{4,}", data.decode("utf-8", errors="replace"))
    yield from re.findall(r"[A-Za-z0-9$.,@ \-]{5,}", data.decode("utf-16-le", errors="replace"))


def decrypted(data: bytes, key: bytes) -> bytes:
    data = data[:len(data) // 16 * 16]
    return subprocess.run(["/usr/bin/openssl", "enc", "-d", "-aes-128-cbc", "-nopad", "-K", key.hex(),
                           "-iv", "0" * 32], input=data, capture_output=True, check=True).stdout


def records(data: bytes):
    """The encrypted records of `data.data`: a window's number and its bytes."""
    at = 0
    while data[at:at + 8] == MAGIC:
        window, length = (int.from_bytes(data[at + 8 + 4 * i:at + 12 + 4 * i], "big") for i in (0, 1))
        if length < 16:
            return
        yield window, data[at + 16:at + length]
        at += length


def said(folder: Path):
    """What one `.savedState` folder says."""
    windows = []
    for file in sorted(path for path in folder.rglob("*") if path.is_file()):
        yield f"# {file.relative_to(folder.parent)} {file.stat().st_size}"
        if file.name == "windows.plist":
            windows = plistlib.loads(file.read_bytes())
            yield from values([{k: v for k, v in window.items() if k != "NSDataKey"} for window in windows])
    keys = {window.get("NSWindowID"): window["NSDataKey"] for window in windows if "NSDataKey" in window}
    file = folder / "data.data"
    count = 0
    for window, data in records(file.read_bytes()) if file.exists() else ():
        if window in keys:
            count += 1
            yield from unpacked(decrypted(data, keys[window]))
    yield f"# {len(windows)} windows, {count} records read"


def folders(place: Path):
    """The app's folders in one place. Their names are its bundle identifier, or since macOS 27 an
    ID that a list beside them gives."""
    listed = place / "ApplicationMapping.plist"
    # An app's description, its folder, the next app's description, and so on.
    pairs = iter(plistlib.loads(listed.read_bytes()) if listed.exists() else [])
    names = {folder for app, folder in zip(pairs, pairs) if APP in values(app)}
    return [folder for folder in sorted(place.glob("*.savedState")) if folder.stem in names | {APP}]


def saved(library: Path) -> list[Path]:
    """Every folder with the app's windows, wherever this macOS keeps them."""
    places = [library / "Saved Application State", *library.glob("Containers/*/Data/Library/Saved Application State"),
              *library.glob("Daemon Containers/*/Data/Library/Saved Application State")]
    return [folder for place in places for folder in folders(place)]


def everything(library: Path) -> str:
    return "\n".join(line for folder in saved(library) for line in said(folder)) + "\n"


def forget(library: Path) -> str:
    """Removes the app's saved windows and its preferences. Says how many of each there were."""
    windows = saved(library)
    for folder in windows:
        for path in folder.iterdir():
            shutil.rmtree(path) if path.is_dir() else path.unlink()
    preferences = [library / "Preferences" / f"{APP}.plist",
                   *library.glob(f"Containers/*/Data/Library/Preferences/{APP}.plist")]
    found = [file for file in preferences if file.exists()]
    for file in found:
        file.unlink()
    return f"forgotten: {len(windows)} folders of windows, {len(found)} of preferences\n"


def forget_here(library: Path) -> str:
    """`forget`, with what would write it all again ended first. Never on a person's Mac."""
    asked = subprocess.run(["/usr/sbin/sysctl", "-n", "kern.hv_vmm_present"], capture_output=True, text=True)
    if asked.stdout.strip() != "1":
        raise RuntimeError("this is no test machine")
    # A test that failed may have left the app open.
    subprocess.run(["pkill", "-9", "-x", "Purser"], check=False)
    said = forget(library)
    subprocess.run(["killall", "cfprefsd"], check=False, stderr=subprocess.DEVNULL)
    return said


def answering(what):
    class Answer(socketserver.StreamRequestHandler):
        def handle(self) -> None:
            try:
                text = what(Path.home() / "Library")
            except Exception as problem:  # noqa: BLE001 - the test shows it
                text = f"# failed: {problem!r}\n"
            self.wfile.write(text.encode())
    return Answer


if __name__ == "__main__":
    if len(sys.argv) > 1:
        socketserver.TCPServer.allow_reuse_address = True
        port = int(sys.argv[1])
        forgetting = socketserver.TCPServer(("127.0.0.1", port + 1), answering(forget_here))
        threading.Thread(target=forgetting.serve_forever, daemon=True).start()
        with socketserver.TCPServer(("127.0.0.1", port), answering(everything)) as server:
            server.serve_forever()
    else:
        print(everything(Path.home() / "Library"), end="")
