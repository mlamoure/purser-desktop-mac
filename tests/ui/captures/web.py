"""The web app's page and the contact sheet, drawn by a headless Chromium.

capture.py runs this with Playwright: web.py <job.json>. Nothing appears on this Mac's desktop.
"""

import json
import re
import sys
from pathlib import Path

from playwright.sync_api import Browser, Page, sync_playwright


def settle(page: Page) -> None:
    # The live socket never goes quiet, so what counts is that the page stops changing.
    page.wait_for_function("""() => {
        const now = document.body.innerText.length + ':' + document.querySelectorAll('*').length;
        const same = window.__last === now && now !== '0:0';
        window.__still = same ? (window.__still || 0) + 1 : 0;
        window.__last = now;
        return window.__still >= 6;
    }""", polling=250, timeout=30_000)


def shoot_page(browser: Browser, job: dict) -> None:
    """The page as the signed-in person sees it, at each size and in both schemes."""
    base = job["url"]
    for scheme in ("light", "dark"):
        context = browser.new_context(color_scheme=scheme, device_scale_factor=2, locale="en-US",
                                      reduced_motion="reduce")
        # Nothing but the synthetic server is reached.
        context.route("**/*", lambda route: route.continue_()
                      if route.request.url.startswith(base + "/") else route.abort())
        signed_in = context.request.post(f"{base}/auth/login", data=job["person"])
        if not signed_in.ok:
            raise SystemExit(f"the web app refused the sign-in: {signed_in.status}")
        path = job["page"]
        for account in context.request.get(f"{base}/accounts?include_closed=true").json():
            path = path.replace("{" + account["path"] + "}", account["id"])
        if "{" in path:
            raise SystemExit(f"no such account in the synthetic ledger: {path}")
        page = context.new_page()
        for size, (width, height) in job["sizes"].items():
            page.set_viewport_size({"width": width, "height": height})
            page.goto(f"{base}/#/{path}")
            # What was pressed at the last size is still open.
            page.reload()
            settle(page)
            for name in job.get("press", []):
                if isinstance(name, list):
                    label, value = name
                    field = page.get_by_label(label, exact=True).last
                    kind = field.evaluate("e => e.type")
                    if kind == "file":
                        field.set_input_files(Path(job["fixtures"]) / value)
                    elif kind == "select-one":
                        field.select_option(label=value)
                    else:
                        field.fill(value)
                    settle(page)
                    continue
                named = re.compile("^" + re.escape(name))
                press = page.get_by_role("button", name=named).or_(
                    page.get_by_role("menuitem", name=named)).or_(page.get_by_text(named)).first
                if press.evaluate("e => !!e.closest('button, [role=menuitem]')"):
                    press.click()
                else:
                    # Words that show a preview under the pointer, which a click would close.
                    press.hover()
                # A preview comes after a pause or an answer, and nothing moves until then.
                page.wait_for_timeout(1500)
                settle(page)
            page.screenshot(path=str(Path(job["folder"]) / f"web--{size}--{scheme}.png"))
        context.close()


def shoot_sheet(browser: Browser, job: dict) -> None:
    page = browser.new_page(viewport={"width": 2100, "height": 1000})
    page.goto((Path(job["folder"]) / "index.html").as_uri())
    page.screenshot(path=str(Path(job["folder"]) / "sheet.png"), full_page=True)


def main() -> None:
    job = json.loads(Path(sys.argv[1]).read_text())
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        {"page": shoot_page, "sheet": shoot_sheet}[job["draw"]](browser, job)
        browser.close()


if __name__ == "__main__":
    main()
