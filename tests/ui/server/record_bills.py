#!/usr/bin/env python3
"""Records the synthetic answers of Bills & income from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_bills.py

It first gives the household what it lacks: a paused and an ended schedule, and a card payment with
its statement. Take the server down afterwards, or the next recording adds them again. Accounts get
the ids they have in `Fixtures/accounts.json`, so record after `record.py`.
"""

from __future__ import annotations

import json
import sys

sys.dont_write_bytecode = True
import check  # noqa: E402
import record  # noqa: E402
import serve  # noqa: E402


class Device(check.Device):
    def send(self, method: str, path: str, body: dict | None = None):
        status, _, data = self.request(method, path, json.dumps(body or {}).encode(), {
            "Authorization": f"Bearer {self.access}", "Content-Type": "application/json"})
        assert status < 300, f"{method} {path}: {status} {data[:300]!r}"
        return json.loads(data) if data else None


def main() -> None:
    info = serve.Server("review").info() or serve.fail("not running: scripts/serve up --profile review")
    device = Device(info)
    device.sign_in()
    today = device.get("/clock")["ledger_today"]

    def named(memo: str) -> dict:
        return next(s for s in device.get("/schedules") if memo in (s["memo"], s["payee"]))

    gym = {"account": "assets.checking", "category": "expenses.health", "rrule": "FREQ=MONTHLY;BYMONTHDAY=12",
           "dtstart": today, "propose": False}
    for payee, amount, step in (("Example Gym", "-45.00", "pause"), ("Example Magazine", "-7.50", "end")):
        made = device.send("POST", "/schedules", {**gym, "payee": payee, "amount": amount})
        device.send("POST", f"/schedules/{made['id']}/{step}")
    payment = device.get(f"/schedules/{named('Example Card payment')['id']}")["instances"][0]
    device.send("POST", "/schedules/statement-balance", {
        "transaction_id": payment["transaction_id"], "statement_balance": "310.25",
        "statement_date": today, "minimum_due": "35.00"})

    schedules = device.get("/schedules")
    power = named("City Power & Light")
    preview = device.send("POST", "/schedules/match-preview", {
        "account": "assets.checking", "schedule_id": power["id"], "payee": power["payee"],
        "memo": power["memo"], "once": False, "rrule": power["rrule"], "dtstart": power["dtstart"],
        "amount_type": "estimated", "amount": power["amount"], "estimate_basis": power["estimate_basis"],
        "amount_match": "any", "match_days": 3, "payee_match": "automatic", "payee_match_texts": []})

    known = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}
    ids = {a["id"]: known.get(a["path"], a["id"])
           for a in device.get("/accounts?include_hidden=true&include_closed=true")}

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        for old, new in ids.items():
            text = text.replace(old, new)
        (record.FIXTURES / "Bills" / f"{name}.json").write_text(text)
        print(f"Bills/{name}.json  {len(text) // 1024} KB")

    write("schedules", schedules)
    write("occurrences", [device.get(f"/schedules/{s['id']}") for s in schedules])
    write("suggestions", device.get("/suggestions/counts"))
    write("match-preview", preview)


if __name__ == "__main__":
    main()
