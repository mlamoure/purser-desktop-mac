"""Captures screens in every variant beside the web's page; scripts/capture calls it. The screens of
one call share a test machine per system, so ten take little longer than their tests.

A screen is a file in this folder, <screen>.json:

    {"test": "SpendingTests/testCapture",      a UI test that opens the screen and calls capture()
     "web": "spending",                        the web app's page, after "#/"; an account by its
                                               path: "accounts/{assets.checking}"
     "press": ["Ask about this page"],         buttons and menu items to press there first, by how
                                               each name begins; ["Amount", "1.00"] fills a field,
                                               chooses in a pop-up, or gives a file of
                                               PurserKit's synthetic fixtures
     "profile": "review"}                      the server's data; "review" when not given

With --audit every screen is also checked by the system's accessibility audit, which fails the run on
what it finds. Then the pictures are the app's alone, at the size its window has, in a folder named
<screen>-audit.

With --setting the machine first gets a display setting that a person can choose, and the folder has
its name too: build/captures/<screen>-contrast/.

It writes build/captures/<screen>/: one picture per system, size and appearance, index.html and
sheet.png with all of them side by side.
"""

from __future__ import annotations

import argparse
import html
import json
import shutil
import struct
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "vm"))
import run  # noqa: E402  (adds the server's folder to the path)
import kit  # noqa: E402
import seed  # noqa: E402
import serve  # noqa: E402

SIZES = ("default", "minimum")
APPEARANCES = ("light", "dark")
# Below this the web app turns into its phone layout, which is not what a Mac window sits beside.
WEB_SMALLEST = (1024, 640)
PLAYWRIGHT = "playwright==1.63.0"


def screens() -> dict[str, dict]:
    return {file.stem: json.loads(file.read_text()) for file in sorted(HERE.glob("*.json"))}


def draw(job: dict) -> None:
    file = Path(job["folder"]) / "job.json"
    file.write_text(json.dumps(job))
    done = subprocess.run(["uv", "run", "--quiet", "--no-project", "--with", PLAYWRIGHT, "python",
                           str(HERE / "web.py"), str(file)], capture_output=True, text=True)
    file.unlink()
    if done.returncode != 0:
        hint = (f"\nChromium is missing: uv run --with {PLAYWRIGHT} playwright install chromium-headless-shell"
                if "Executable doesn't exist" in done.stderr else "")
        raise SystemExit(f"capture: the {job['draw']} could not be drawn: {done.stderr.strip()[-800:]}{hint}")


def attachments(result: Path) -> dict[str, Path]:
    """The pictures of a result bundle, by name."""
    if not result.exists():
        return {}
    exported = result.parent / "attachments"
    shutil.rmtree(exported, ignore_errors=True)
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
                    "--output-path", str(exported)], capture_output=True, check=True)
    return {attachment["suggestedHumanReadableName"]: exported / attachment["exportedFileName"]
            for test in json.loads((exported / "manifest.json").read_text())
            for attachment in test["attachments"]}


def pictures(screen: str, system: str, files: dict[str, Path], folder: Path, sizes=SIZES) -> list[str]:
    """Copies a screen's variants to its folder; the names of those that are missing."""
    missing = []
    for size in sizes:
        for appearance in APPEARANCES:
            variant = f"{screen}--{size}--{appearance}"
            found = next((file for name, file in files.items() if name.startswith(variant)), None)
            if found:
                shutil.copy(found, folder / f"macos-{system}--{size}--{appearance}.png")
            else:
                missing.append(f"macOS {system} {size} {appearance}")
    return missing


def dimensions(picture: Path) -> tuple[int, int]:
    with picture.open("rb") as file:
        return struct.unpack(">II", file.read(24)[16:24])


def sheet(screen: str, systems: list[str], folder: Path) -> None:
    columns = [(f"macos-{system}", f"macOS {system}") for system in systems] + [("web", "Web")]
    head = "".join(f"<th>{html.escape(title)}</th>" for _, title in columns)
    rows = "".join(
        f"<tr><th>{size}<br>{appearance}</th>" + "".join(
            f'<td class="{appearance}"><a href="{key}--{size}--{appearance}.png">'
            f'<img src="{key}--{size}--{appearance}.png" alt="{title}, {size}, {appearance}"></a></td>'
            for key, title in columns) + "</tr>"
        for size in SIZES for appearance in APPEARANCES)
    (folder / "index.html").write_text(
        "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'>"
        f"<title>{html.escape(screen)}</title><style>"
        "body{font:14px -apple-system,sans-serif;margin:24px;background:#8a8a8e}"
        "table{border-collapse:collapse;width:100%;table-layout:fixed}th:first-child{width:80px}"
        "th{text-align:left;vertical-align:top;padding:6px}td{padding:10px;vertical-align:top}"
        "img{max-width:100%;display:block}</style>"
        f"<h1>{html.escape(screen)}</h1><table><tr><th></th>{head}</tr>{rows}</table>")
    draw({"draw": "sheet", "folder": str(folder)})


def place(name: str, setting: str | None, audit: bool = False) -> Path:
    return run.BUILD / "captures" / "-".join(filter(None, (name, setting, audit and "audit")))


def beside_the_web(name: str, screen: dict, systems: list[str], info: dict, setting: str | None) -> str:
    """Draws the web's page at the size of the app's window, and the sheet of all pictures."""
    folder = place(name, setting)
    scale = 2
    sizes = {}
    for size in SIZES:
        width, height = dimensions(folder / f"macos-{systems[0]}--{size}--light.png")
        sizes[size] = [max(width // scale, WEB_SMALLEST[0]), max(height // scale, WEB_SMALLEST[1])]
    draw({"draw": "page", "folder": str(folder), "url": info["web"], "page": screen["web"], "sizes": sizes,
          "press": screen.get("press", []), "fixtures": str(kit.FIXTURES),
          "person": {"email": seed.ADMIN_EMAIL, "password": seed.ADMIN_PASSWORD}})
    sheet(folder.name, systems, folder)
    return str((folder / "sheet.png").relative_to(run.ROOT))


def take(chosen: dict[str, dict], info: dict, systems: list[str], limit: float | None,
         setting: str | None = None, audit: bool = False) -> tuple[bool, dict]:
    """Takes the app's pictures of screens that show the same server's data, and gives the screens that
    have all of theirs. A test that fails costs only its own screens."""
    tests = sorted({screen["test"] for screen in chosen.values()})
    first = next(iter(chosen))
    label = first if len(chosen) == 1 else f"{first}-and-{len(chosen) - 1}-more"
    label += f"-{setting}" if setting else ""
    label += "-audit" if audit else ""
    done = run.run_all(systems, info, tests, limit or max(run.LIMIT, 10 + 2 * len(tests)), label, setting, audit)
    passed = all(ok for ok, _ in done.values())
    files = {system: attachments(done[system][1]) for system in systems}
    whole = {}
    for name, screen in chosen.items():
        folder = place(name, setting, audit)
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)
        missing = [lost for system in systems for lost in pictures(
            name, system, files[system], folder, SIZES[:1] if audit else SIZES)]
        if missing:
            passed = False
            print(f"FAIL  {name}: no picture of {', '.join(missing)}: does {screen['test']} pass, and call "
                  f'capture("{name}")?', flush=True)
        else:
            whole[name] = screen
    for system in systems:
        shutil.rmtree(done[system][1].parent / "attachments", ignore_errors=True)
    return passed, whole


def draw_all(whole: dict[str, dict], info: dict, systems: list[str], setting: str | None = None) -> bool:
    passed = True
    with ThreadPoolExecutor(4) as pool:
        jobs = {name: pool.submit(beside_the_web, name, screen, systems, info, setting)
                for name, screen in whole.items()}
    for name, job in jobs.items():
        try:
            print(f"ok    {job.result()}", flush=True)
        except SystemExit as stopped:
            passed = False
            print(f"FAIL  {name}: {stopped}", flush=True)
    return passed


def main() -> int:
    known = screens()
    parser = argparse.ArgumentParser(prog="scripts/capture", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("screens", nargs="+", metavar="screen", choices=sorted(known),
                        help="one or more of: " + ", ".join(sorted(known)))
    parser.add_argument("--os", choices=[*run.guest.SYSTEMS, "all"], default="all", help="default: all")
    parser.add_argument("--setting", choices=sorted(run.SETTINGS),
                        help="Increase Contrast, Reduce Transparency (opaque), Reduce Motion (still) or a purple accent")
    parser.add_argument("--audit", action="store_true", help="check each screen's accessibility, without the web's page")
    parser.add_argument("--limit", type=run.minutes, metavar="MINUTES",
                        help="stop a run that takes longer in its machine "
                             f"(default: {run.LIMIT}, or more for more than ten tests)")
    args = parser.parse_args()
    profiles: dict[str, dict[str, dict]] = {}
    for name in dict.fromkeys(args.screens):
        profiles.setdefault(known[name].get("profile", "review"), {})[name] = known[name]
    systems, passed = run.systems(args.os), True
    for profile, chosen in profiles.items():
        info = serve.Server(profile).up()
        taken, whole = take(chosen, info, systems, args.limit, args.setting, args.audit)
        if args.audit:
            passed = taken and passed
            continue
        passed = draw_all(whole, info, systems, args.setting) and taken and passed
    return 0 if passed else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except run.Interrupted as stopped:
        sys.exit(stopped.args[0])
