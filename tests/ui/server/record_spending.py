#!/usr/bin/env python3
"""Records what Spending reads from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_spending.py

One file has the answer to each request of the page for the periods below, by the request itself.
"Today" is the day in Fixtures/clock.json, and accounts have the ids of Fixtures/accounts.json, so
record after `record.py`.
"""

from __future__ import annotations

import json
import sys
from calendar import monthrange
from datetime import date, timedelta
from urllib.parse import quote

sys.dont_write_bytecode = True
import check  # noqa: E402
import record  # noqa: E402
import serve  # noqa: E402

TODAY = date.fromisoformat(json.loads((record.FIXTURES / "clock.json").read_text())["ledger_today"])
OPENED = ("expenses.housing", "expenses.utilities")


def month(day: date, later: int = 0) -> date:
    index = day.year * 12 + day.month - 1 + later
    return date(index // 12, index % 12 + 1, 1)


def end(day: date) -> date:
    return day.replace(day=monthrange(day.year, day.month)[1])


def back(first: date, last: date, months: int) -> tuple[date, date]:
    """The same days `months` earlier; a month's last day stays the last day."""
    to = month(last, -months)
    return month(first, -months), end(to) if last == end(last) else to.replace(day=min(last.day, end(to).day))


def before(first: date, last: date) -> tuple[date, date]:
    """As many days, just before."""
    return first - (last - first) - timedelta(days=1), first - timedelta(days=1)


def periods() -> list[tuple[date, date, tuple[date, date]]]:
    this, day = month(TODAY), timedelta(days=1)
    named = [(this, TODAY, 1), (month(this, -1), this - day, 1), (month(this, -((this.month - 1) % 3)), TODAY, 3),
             (this.replace(month=1), TODAY, 12), (month(this, -11), TODAY, 12),
             # One step further back than last month, and the first bar of the chart.
             (month(this, -2), end(month(this, -2)), 1), (month(this, -11), end(month(this, -11)), 1)]
    # Custom dates: as they start, and from the tenth on.
    custom = [(this, TODAY), (this.replace(day=10), TODAY)]
    return [(a, b, back(a, b, n)) for a, b, n in named] + [(a, b, before(a, b)) for a, b in custom]


def requests(accounts: str) -> list[str]:
    found = []

    def add(path: str, **query: object) -> None:
        found.append(path + "?" + "&".join(f"{k}={quote(str(v))}" for k, v in query.items()) + accounts)

    for first, last, (was_first, was_last) in periods()[:1] if accounts else periods():
        days = {"start": first, "end": last}
        add("/charts/spending", **days, previous_start=was_first, previous_end=was_last, limit=200)
        months = max((last.year - first.year) * 12 + last.month - first.month + 1, 12)
        span = {"start": month(last, 1 - months), "end": last}
        for category in ("expenses", *OPENED[:1]):
            add("/spending/summary", group_by="month", **span, category=category, limit=months)
        add("/spending/summary", group_by="category", rollup="true", **span, limit=200)
        for category in OPENED:
            add("/spending/summary", group_by="category", rollup="true", category=category, **days, limit=200)
        add("/spending/summary", group_by="payee", **days, limit=50)
        add("/spending/summary", group_by="payee", start=was_first, end=was_last, limit=200)
    return found


def main() -> None:
    info = serve.Server("review").info() or serve.fail("not running: scripts/serve up --profile review")
    device = check.Device(info)
    device.sign_in()
    there = {account["path"]: account["id"] for account in device.get("/accounts")}
    kept = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}
    # The Overview's chart leads to any of this month's categories, whose months are then shown.
    first, last, _ = periods()[0]
    bars = device.get(f"/charts/spending?start={first}&end={last}&limit=200")["bars"]
    chosen = [f"/spending/summary?group_by=month&start={month(last, -11)}&end={last}&category={bar['key']}&limit=12"
              for bar in bars]
    everyday = "assets.everyday_checking"
    answers = {}
    for accounts in ("", f"&exclude_accounts={there[everyday]}"):
        for path in requests(accounts) + ([] if accounts else chosen):
            answer = device.get(path)
            name, query = path.replace(there[everyday], kept[everyday]).split("?")
            answers[f"{name}?{'&'.join(sorted(query.split('&')))}"] = answer
    nothing = "/spending/summary?group_by=category&limit=1&rollup=true"
    answers[nothing] = device.get(nothing)
    folder = record.FIXTURES / "Spending"
    folder.mkdir(exist_ok=True)
    text = json.dumps(answers, ensure_ascii=False, separators=(",", ":")) + "\n"
    (folder / "answers.json").write_text(text)
    print(f"Spending/answers.json  {len(answers)} answers, {len(text) // 1024} KB")


if __name__ == "__main__":
    main()
