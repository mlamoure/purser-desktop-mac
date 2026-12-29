#!/usr/bin/env python3
"""Proves which changes of a budget's amounts one call takes back exactly.

    scripts/serve up --profile review && python3 tests/ui/server/check_budgets.py

The app offers Undo for exactly the changes this finds reversible (`BudgetEdit.reversal`): those that
write over a version that is there. It makes a budget of its own and deletes it again.
"""

from __future__ import annotations

import json
import sys

sys.dont_write_bytecode = True
import serve  # noqa: E402
from record_budgets import Device  # noqa: E402

FOOD, FUEL, INSURANCE = "expenses.food", "expenses.transport.fuel", "expenses.insurance"
KEPT = ("category", "effective_from", "period", "amount", "month_amounts", "ended", "next_change", "versions")


def main() -> None:
    info = next(filter(None, (serve.Server(p).info() for p in serve.PROFILES)), None)
    device = Device(info or serve.fail("not running: scripts/serve up --profile review"))
    device.sign_in()
    year = int(device.get("/clock")["ledger_today"][:4])
    start, later = f"{year - 1}-01-01", f"{year}-03-01"
    winter = ["95.00", "90.00"] + [None] * 10
    budget = device.send("POST", "/budgets", {
        "name": "Undo check", "starts_on": start, "activate": False, "lines": [
            {"category": FOOD, "amount": "300.00", "period": "monthly"},
            {"category": FUEL, "amount": "60.00", "period": "monthly", "month_amounts": winter},
            {"category": INSURANCE, "amount": "900.00", "period": "yearly"}]})["id"]
    path = f"/budgets/{budget}"

    def lines() -> dict:
        detail = device.get(f"{path}?history=true")
        found = detail["lines"] + (detail["upcoming_lines"] or [])
        return {line["category"]: {key: line[key] for key in KEPT} for line in found}

    def figures() -> list:
        return [device.get(f"{path}/status?period={p}")["totals"]
                for p in (start[:4], later[:4], later[:7], f"{year}-12", str(year + 1))]

    def put(*entries: dict) -> None:
        device.send("PUT", f"{path}/lines", {"lines": list(entries)})

    def entry(category: str, day: str, amount: str, **more) -> dict:
        return {"category": category, "amount": amount, "effective_from": day, "remove": False, **more}

    put(entry(FOOD, later, "320.00"))
    cases = {
        "an amount on its own date": (
            [entry(FOOD, later, "350.00")],
            [entry(FOOD, later, "320.00", period="monthly", month_amounts=None)], True),
        "an amount with seasonal ones, which it keeps": (
            [entry(FUEL, start, "70.00")],
            [entry(FUEL, start, "60.00", period="monthly", month_amounts=winter)], True),
        "seasonal amounts, cleared": (
            [entry(FUEL, start, "60.00", month_amounts=None)],
            [entry(FUEL, start, "60.00", period="monthly", month_amounts=winter)], True),
        "seasonal amounts, first set": (
            [entry(FOOD, later, "320.00", month_amounts=winter)],
            [entry(FOOD, later, "320.00", period="monthly", month_amounts=None)], True),
        "a yearly amount": (
            [entry(INSURANCE, start, "950.00")],
            [entry(INSURANCE, start, "900.00", period="yearly")], True),
        "every version from the start": (
            [entry(FOOD, start, "400.00", period="monthly"), entry(FOOD, later, "400.00", period="monthly")],
            [entry(FOOD, start, "300.00", period="monthly", month_amounts=None),
             entry(FOOD, later, "320.00", period="monthly", month_amounts=None)], True),
        # The figures come back, but the date stays: a later change from before it would stop there.
        "an amount on a new date": (
            [entry(FUEL, later, "75.00")],
            [entry(FUEL, later, "60.00", period="monthly", month_amounts=winter)], False),
    }
    failed = 0
    try:
        for name, (change, reverse, is_exact) in cases.items():
            before, sums = lines(), figures()
            put(*change)
            assert lines() != before, f"{name}: nothing changed"
            put(*reverse)
            exact, same_sums = lines() == before, figures() == sums
            ok = exact == is_exact and same_sums
            failed += not ok
            print(f"{'ok  ' if ok else 'FAIL'} {name}: {'restored exactly' if exact else 'leaves a version'}"
                  f"{'' if same_sums else ', and other figures'}")
    finally:
        status, _, data = device.request("DELETE", path, headers={"Authorization": f"Bearer {device.access}"})
        assert status < 300, data
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
