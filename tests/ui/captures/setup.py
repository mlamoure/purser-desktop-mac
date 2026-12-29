"""The setup of a new server beside the web's, light and dark. Nothing appears on this Mac.

    scripts/ui --os 27 --profile new SetupCaptureTests
    uv run --no-project --with playwright==1.63.0 python tests/ui/captures/setup.py

The Connect window has no sizes of its own to compare, and each step comes once, so scripts/capture
does not apply: this takes the window's pictures from the run's result bundle, goes through the web's
steps on the same server, made new again, and writes build/captures/setup/index.html and sheet.png.
"""

from __future__ import annotations

import html
import json
import shutil
import ssl
import subprocess
import sys
import urllib.request
from base64 import b64encode
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "server")]
import seed  # noqa: E402
import serve  # noqa: E402
from playwright.sync_api import Page, sync_playwright  # noqa: E402
from web import settle  # noqa: E402

FOLDER = serve.ROOT / "build" / "captures" / "setup"
RESULT = serve.ROOT / "build" / "ui" / "macos-27" / "result.xcresult"
# Each picture of the window, and the web's that belongs beside it.
STEPS = {"1-admin": "admin", "2-wrong-code": "wrong-code", "3-key": "key", "4-feed": "feed", "5-map": "map",
         "6-history": "history", "7-agent": "agent", "8-sign-in": "sign-in", "9-one-time-code": "reset",
         "10-app-too-old": None, "11-server-too-old": None}
TOKEN = b64encode(b"https://purser.suite.test:8443/simplefin/claim").decode()


def new_server(info: dict) -> str:
    trust = ssl.create_default_context(cafile=str(Path(info["state"]) / "ca.pem"))
    request = urllib.request.Request(f"https://127.0.0.1:{info['https_port']}/_suite/new-server",
                                     data=b'{"action": "empty"}',
                                     headers={"X-Suite-Control": info["control_key"]})
    with urllib.request.urlopen(request, context=trust) as answer:
        return json.load(answer)["setup_code"]


def web(page: Page, base: str, code: str, scheme: str) -> None:
    def shoot(name: str) -> None:
        settle(page)
        page.screenshot(path=str(FOLDER / f"web-{name}--{scheme}.png"), full_page=True)

    def create(code: str) -> None:
        page.get_by_label("Setup code").fill(code)
        page.get_by_label("Email").fill(seed.ADMIN_EMAIL)
        page.get_by_label("Password").fill(seed.ADMIN_PASSWORD)
        page.get_by_role("button", name="Create admin").click()

    page.goto(base)
    shoot("admin")
    create("WRNG-WRNG-WRNG-WRNG")
    shoot("wrong-code")
    create(code)
    page.get_by_role("checkbox").wait_for()
    shoot("key")
    page.get_by_role("checkbox").check()
    page.get_by_role("button", name="Continue").click()
    page.get_by_role("button", name="Connect & Fetch").or_(page.get_by_role("button", name="Connect & fetch")).wait_for()
    shoot("feed")
    page.get_by_role("textbox").first.fill(TOKEN)
    page.get_by_role("button", name="Connect & fetch").or_(page.get_by_role("button", name="Connect & Fetch")).click()
    page.get_by_text("Savings").first.wait_for()
    shoot("map")
    page.get_by_role("button", name="Continue").click()
    shoot("history")
    page.get_by_role("button", name="Skip").first.click()
    shoot("agent")
    page.context.clear_cookies()
    page.goto(base)
    page.reload()
    shoot("sign-in")
    page.goto(f"{base}/#/reset-password")
    page.reload()
    shoot("reset")


def mac() -> None:
    """The window's pictures, out of the last run's result bundle."""
    exported = FOLDER / "attachments"
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(RESULT), "--output-path",
                    str(exported)], capture_output=True, check=True)
    for test in json.loads((exported / "manifest.json").read_text()):
        for found in test["attachments"]:
            name = found["suggestedHumanReadableName"]
            for step in STEPS:
                for scheme in ("light", "dark"):
                    if name.startswith(f"setup-{step}--{scheme}"):
                        shutil.copy(exported / found["exportedFileName"], FOLDER / f"mac-{step}--{scheme}.png")
    shutil.rmtree(exported)


def main() -> None:
    info = serve.Server("new").info() or serve.fail("not running: scripts/serve up --profile new")
    shutil.rmtree(FOLDER, ignore_errors=True)
    FOLDER.mkdir(parents=True)
    mac()
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        for scheme in ("light", "dark"):
            code = new_server(info)
            context = browser.new_context(color_scheme=scheme, device_scale_factor=2, locale="en-US",
                                          reduced_motion="reduce", viewport={"width": 1024, "height": 640})
            context.route("**/*", lambda route: route.continue_()
                          if route.request.url.startswith(info["web"] + "/") else route.abort())
            web(context.new_page(), info["web"], code, scheme)
            context.close()
        cells = [(step, [(f"{side}-{name}--{scheme}.png", scheme) for scheme in ("light", "dark")
                         for side, name in (("mac", step), ("web", beside)) if name])
                 for step, beside in STEPS.items()]
        rows = "".join(f"<tr><th>{html.escape(step)}</th>" + "".join(
            f'<td class="{scheme}"><img src="{file}" alt="{file}"></td>' for file, scheme in row) + "</tr>"
            for step, row in cells)
        (FOLDER / "index.html").write_text(
            "<!doctype html><meta charset=utf-8><title>setup</title><style>body{font:14px -apple-system,sans-serif;"
            "margin:24px;background:#8a8a8e}table{width:100%;table-layout:fixed}th:first-child{width:110px}"
            "td,th{vertical-align:top;text-align:left;padding:8px}img{max-width:100%}</style>"
            f"<h1>Setup</h1><table>{rows}</table>")
        page = browser.new_page(viewport={"width": 2400, "height": 1000})
        page.goto((FOLDER / "index.html").as_uri())
        page.screenshot(path=str(FOLDER / "sheet.png"), full_page=True)
        browser.close()
    print(f"ok    {(FOLDER / 'sheet.png').relative_to(serve.ROOT)}")


if __name__ == "__main__":
    main()
