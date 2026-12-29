"""Writes the licences of the Swift packages a build uses into one file, for About Purser.

    python3 scripts/lib/notices.py <a folder in Xcode's derived data> <file to write>

The packages are those Xcode resolved for this very build, so a new or updated one is in the file
without anybody thinking of it. A package without a licence file fails the build.
"""

import json
import sys
from pathlib import Path

NAMES = ("license", "licence", "copying", "notice")


def packages_folder(inside: Path) -> Path:
    """Xcode keeps the packages beside the build's products, at a depth that differs for archives."""
    for folder in [inside, *inside.parents]:
        if (folder / "SourcePackages/workspace-state.json").is_file():
            return folder / "SourcePackages"
    raise SystemExit(f"error: no SourcePackages in or above {inside}")


def packages(folder: Path) -> list[tuple[str, str, Path]]:
    """Name, version and checkout of each package from elsewhere, by name."""
    state = json.loads((folder / "workspace-state.json").read_text())
    found = []
    for package in state["object"]["dependencies"]:
        if package["packageRef"]["kind"] in ("root", "fileSystem", "localSourceControl"):
            continue
        # Part of this app, under its own licence.
        if package["packageRef"].get("identity") == "purser-kit-swift":
            continue
        checkout = package["state"].get("checkoutState", {})
        version = checkout.get("version") or checkout.get("revision", "")[:12] or package["state"].get("version", "")
        kind = "checkouts" if checkout else "registry/downloads"
        found.append((package["packageRef"]["name"], version, folder / kind / package["subpath"]))
    return sorted(found, key=lambda package: package[0].lower())


def notices(found: list[tuple[str, str, Path]]) -> str:
    parts = ["Purser for Mac is built with the packages below. Each keeps its own licence."]
    for name, version, checkout in found:
        files = sorted(file for file in checkout.iterdir()
                       if file.is_file() and file.stem.lower() in NAMES)
        if not any(file.stem.lower() != "notice" for file in files):
            raise SystemExit(f"error: {name} has no licence file in {checkout}")
        title = f"{name} {version}".strip()
        parts.append(f"{'=' * 72}\n{title}\n{'=' * 72}")
        parts += [file.read_text(encoding="utf-8").strip() for file in files]
    return "\n\n".join(parts) + "\n"


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    Path(sys.argv[2]).write_text(notices(packages(packages_folder(Path(sys.argv[1])))), encoding="utf-8")
