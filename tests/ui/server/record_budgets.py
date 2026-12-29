#!/usr/bin/env python3
"""Records the synthetic answers of Budgets from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_budgets.py

It first gives the household what it lacks: lines under a category that has none itself, seasonal
amounts, a budget that has not started whose lines add up to more than their parent, and an archived
one. Take the server down afterwards, or the next recording adds them again. The active budget gets
the id it has in `Fixtures/Overview/budgets.json`, so record after `record.py`.
"""

from __future__ import annotations

import json
import sys

sys.dont_write_bytecode = True
import check  # noqa: E402
import record  # noqa: E402
import serve  # noqa: E402

NEXT = "00000000-0000-4000-8000-00000000b002"
OLD = "00000000-0000-4000-8000-00000000b003"


class Device(check.Device):
    def send(self, method: str, path: str, body: dict):
        status, _, data = self.request(method, path, json.dumps(body).encode(), {
            "Authorization": f"Bearer {self.access}", "Content-Type": "application/json"})
        assert status < 300, f"{method} {path}: {status} {data[:300]!r}"
        return json.loads(data) if data else None


def main() -> None:
    info = serve.Server("review").info() or serve.fail("not running: scripts/serve up --profile review")
    device = Device(info)
    device.sign_in()
    assert len(device.get("/budgets?include_archived=true")) == 1, "recorded before: scripts/serve down first"
    active = device.get("/budgets")[0]
    today = device.get("/clock")["ledger_today"]
    year = int(today[:4])

    def line(category: str, amount: str, **more) -> dict:
        return {"category": category, "amount": amount, "period": "monthly", **more}

    winter = ["95.00", "95.00"] + [None] * 9 + ["80.00"]
    device.send("PUT", f"/budgets/{active['id']}/lines", {"lines": [
        line("expenses.entertainment.games", "25.00", effective_from=active["starts_on"]),
        line("expenses.entertainment.streaming", "40.00", effective_from=active["starts_on"]),
        line("expenses.auto.fuel", "60.00", effective_from=active["starts_on"], month_amounts=winter)]})
    ahead = device.send("POST", "/budgets", {
        "name": "Next year", "starts_on": f"{year + 1}-01-01", "activate": False, "lines": [
            line("expenses.food", "400.00"), line("expenses.food.groceries", "350.00"),
            line("expenses.food.restaurants", "120.00"),
            {"category": "expenses.insurance", "amount": "900.00", "period": "yearly"}]})
    old = device.send("POST", "/budgets", {
        "name": "Old plan", "starts_on": f"{year}-01-01", "activate": False,
        "lines": [line("expenses.groceries", "280.00")]})
    device.send("PATCH", f"/budgets/{old['id']}", {"archived": True})

    known = json.loads((record.FIXTURES / "Overview" / "budgets.json").read_text())[0]["id"]
    ids = {active["id"]: known, ahead["id"]: NEXT, old["id"]: OLD}
    periods = {active["id"]: [f"{year}-09", f"{year}-10", f"{year}-11"], ahead["id"]: [], old["id"]: []}

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        for real, fixed in ids.items():
            text = text.replace(real, fixed)
        (record.FIXTURES / "Budgets").mkdir(exist_ok=True)
        (record.FIXTURES / "Budgets" / f"{name}.json").write_text(text)
        print(f"Budgets/{name}.json  {len(text) // 1024} KB")

    write("budgets", device.get("/budgets?include_archived=true"))
    write("details", {b: device.get(f"/budgets/{b}?history=true") for b in ids})
    asked = [(b, p) for b in ids for p in [*periods[b], today[:7], f"{year + 1}-01", str(year), str(year + 1)]]
    write("status", {f"{b}/{p}": device.get(f"/budgets/{b}/status?period={p}") for b, p in asked})
    write("charts", {f"{b}/{p}": device.get(f"/budgets/{b}/charts/actual?period={p}") for b, p in asked})
    write("suggestions", {n: device.get(f"/budgets/suggest?lookback_months={n}") for n in ("3", "6", "12")})


if __name__ == "__main__":
    main()
