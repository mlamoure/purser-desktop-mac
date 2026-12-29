#!/usr/bin/env python3
"""Records the account page's synthetic answers from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_editing.py

Harbor Checking (registers.py) has a row in every state. Its answers stand for Joint Checking's in
synthetic mode, whose accounts are those of Fixtures/accounts.json, with every day moved so that the
day of clock.json is today. The marks at the end change the server's rows and put them back.
record_editing.py runs this file: the changes it records are changes of these rows.
"""

from __future__ import annotations

import json
import re
import sys
import urllib.error
import urllib.request
from datetime import date, timedelta

sys.dont_write_bytecode = True
import record  # noqa: E402
import registers  # noqa: E402
import seed  # noqa: E402
import serve  # noqa: E402

FOLDER = record.FIXTURES / "Account"
STANDS_FOR = "assets.joint_checking"
EVERY = "&status=pending&status=posted&status=unmatched&status=upcoming&include_voided=true"


def refused(server: seed.Client, path: str, body: dict) -> object:
    """The answer of a change the server refuses."""
    request = urllib.request.Request(server.base + path, json.dumps(body).encode(), method="PUT",
                                     headers={"Content-Type": "application/json"})
    try:
        server.opener.open(request)
    except urllib.error.HTTPError as answer:
        return json.loads(answer.read())
    raise SystemExit(f"{path} was not refused: the app may offer Undo for more rows now")


def main():
    """Returns the function that writes a fixture, for record_editing.py."""
    info = serve.Server("review").info() or serve.fail("not running: scripts/serve up --profile review")
    server = seed.Client(info["web"])
    server.call("POST", "/auth/login", {"email": seed.ADMIN_EMAIL, "password": seed.ADMIN_PASSWORD})

    def get(path: str):
        return server.call("GET", path)

    accounts = {a["path"]: a["id"] for a in get("/accounts?include_closed=true")}
    harbor = accounts[registers.CHECKING]
    shown = json.loads((record.FIXTURES / "accounts.json").read_text())
    synthetic = {a["path"]: a for a in shown}
    joint = synthetic[STANDS_FOR]
    then = date.fromisoformat(json.loads((record.FIXTURES / "clock.json").read_text())["ledger_today"])
    moved = then - date.fromisoformat(get("/clock")["ledger_today"])

    def write(name: str, answer: object, folder=FOLDER) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":"))
        text = text.replace(harbor, joint["id"]).replace(registers.CHECKING, STANDS_FOR)
        text = text.replace("Harbor Checking", joint["name"])
        text = re.sub(r"\b(20\d\d-\d\d-\d\d)\b",
                      lambda day: (date.fromisoformat(day[1]) + moved).isoformat(), text)
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.json").write_text(text + "\n")
        print(f"{folder.name}/{name}.json  {len(text) // 1024} KB")

    # Every account's own page, and Harbor Checking's for the one it stands for.
    write("details", [get(f"/accounts/{harbor}")] + [
        {**get(f"/accounts/{accounts[path]}"), "id": account["id"]}
        for path, account in synthetic.items() if path in accounts and path != STANDS_FOR])

    rows = get(f"/transactions?account={harbor}&limit=200{EVERY}")["items"]
    lists = {name: [t["id"] for t in get(f"/transactions?account={harbor}&limit=200&{query}")["items"]]
             for name, query in {"unmatched": "status=unmatched", "upcoming": "status=upcoming",
                                 "pending": "status=pending", "posted": "status=posted",
                                 "review": "needs_review=true" + EVERY}.items()}
    write("rows", {"items": rows, "lists": lists,
                   "misspelled": get(f"/transactions?account={harbor}&q=cofee")})

    # One history for each way a row came to be, and one with changes.
    kinds: dict[str, str] = {}
    for row in rows:
        kind = f"{row['origin']}-{bool(row.get('memo'))}-{bool(row.get('schedule'))}-{bool(row.get('void'))}"
        kinds.setdefault(kind, row["id"])
    write("history", {number: get(f"/transactions/{number}/history") for number in kinds.values()})

    # What marking a row and taking the mark away leaves: the proof behind Undo. This release refuses
    # a row that is not posted, and says why.
    steps, refusal = [], None
    for row in rows:
        if row["clearing_status"] != "not_cleared":
            continue
        path = f"/transactions/{row['id']}"
        if row["status"] != "posted":
            refusal = refusal or refused(server, f"{path}/cleared", {"cleared": True, "account": harbor})
            continue
        steps.append({"before": get(f"{path}?account={harbor}"),
                      "marked": server.call("PUT", f"{path}/cleared", {"cleared": True, "account": harbor}),
                      "unmarked": server.call("PUT", f"{path}/cleared", {"cleared": False, "account": harbor}),
                      "after": get(f"{path}?account={harbor}")})
    write("chart", {days: get(f"/accounts/{harbor}/charts/balance?history=3m&forecast={days}")
                    for days in ("30", "365")})
    write("marks", {"steps": steps, "refusal": refusal})
    return write


if __name__ == "__main__":
    main()
