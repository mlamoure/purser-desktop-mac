#!/usr/bin/env python3
"""Records what the Account menu's options do: settings, reconcile, merge, close and reopen.

    scripts/serve down --profile review; scripts/serve up --profile review
    python3 tests/ui/server/record_account_options.py

It asks with the bodies the app sends and writes `Fixtures/AccountOptions/`. Synthetic mode shows the
lists and works out the rest as the server does; a test holds its answers against these. Harbor
Checking (registers.py) stands for the synthetic Joint Checking. Run it on a freshly started server
and stop that server afterwards. The server must know `GET /accounts/{id}/not-cleared`.
"""

from __future__ import annotations

import json
import re
import sys
from datetime import date, timedelta
from decimal import Decimal

sys.dont_write_bytecode = True
import kit  # noqa: E402
import record  # noqa: E402
import record_editing as editing  # noqa: E402
import registers  # noqa: E402
import serve  # noqa: E402

HARBOR, JOINT, CARD = registers.CHECKING, "assets.joint_checking", registers.CARD
FOLDER = record.FIXTURES / "AccountOptions"

# The bank rows that split entries wait for, which only a feed brings.
ROWS = r'''
import json, sys, uuid
from datetime import date
from decimal import Decimal
from purser import crypto, db, ledger, split_backing
from purser.core import ledger as core
from purser.models import Connection, RawFetch
with db.get_sessionmaker()() as s:
    bank = Connection(provider="simplefin", status="disabled"); s.add(bank); s.flush()
    raw = RawFetch(connection_id=bank.id, content_hash=uuid.uuid4().hex, payload_enc=crypto.encrypt("{}"))
    s.add(raw); s.flush()
    for amount, payee, day in json.loads(sys.argv[1]):
        ledger.create_flat_transaction(
            s, account_ref="assets.joint_checking", category_ref="income.salary", amount=Decimal(amount),
            date=date.fromisoformat(day), payee_name=payee, description=payee.upper(),
            requested_status=core.Status.POSTED, origin=core.Origin.IMPORT, token=None,
            source_fetch_id=raw.id, content_hash=uuid.uuid4().hex)
    s.commit()
'''


class Recorder:
    def __init__(self) -> None:
        self.home = editing.Household()
        shown = json.loads((record.FIXTURES / "accounts.json").read_text())
        self.synthetic = {a["path"]: a["id"] for a in shown}
        day = json.loads((record.FIXTURES / "clock.json").read_text())["ledger_today"]
        self.moved = date.fromisoformat(day) - self.home.today
        self.ids: dict[str, str] = {self.home.accounts[HARBOR]: self.synthetic[JOINT]}
        for path, number in self.synthetic.items():
            if path in self.home.accounts and path != JOINT:
                self.ids[self.home.accounts[path]] = number

    def write(self, name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":"))
        for old, new in self.ids.items():
            text = text.replace(old, new)
        text = text.replace(HARBOR, JOINT).replace("Harbor Checking", "Joint Checking")
        text = re.sub(r"\b(20\d\d-\d\d-\d\d)\b",
                      lambda day: (date.fromisoformat(day[1]) + self.moved).isoformat(), text)
        FOLDER.mkdir(exist_ok=True)
        (FOLDER / f"{name}.json").write_text(text + "\n")
        print(f"{FOLDER.name}/{name}.json  {len(text) // 1024} KB")

    def ask(self, path: str, body: object, method: str = "POST") -> dict:
        status, answer = self.home.ask(method, path, body)
        return {"method": method, "path": path, "body": body, "status": status, "answer": answer}

    def account(self, path: str) -> str:
        return f"/accounts/{self.home.accounts[path]}"

    # ---- settings ----

    def change(self, path: str, body: dict) -> dict:
        """One change, and what it left different on the account."""
        before = self.home.get(self.account(path))
        step = self.ask(self.account(path), body, "PATCH")
        after = self.home.get(self.account(path))
        kept = {k: v for k, v in after.items() if v != before[k] and k not in ("bank_snapshot", "asset")}
        return {**step, "answer": step["answer"] if step["status"] >= 300 else None, "changed": kept}

    def settings(self) -> list[dict]:
        steps = [(HARBOR, {"name": "House Checking"}), (HARBOR, {"name": "Harbor Checking"}),
                 (HARBOR, {"description": "For the house"}), (HARBOR, {"description": None}),
                 (HARBOR, {"type": "cash"}), (HARBOR, {"type": "checking"}),
                 (HARBOR, {"min_balance": "750.00"}), (HARBOR, {"min_balance": None}),
                 (HARBOR, {"feed_invert": True}), (HARBOR, {"feed_invert": False}),
                 (HARBOR, {"feed_start": self.home.ago(200)}), (HARBOR, {"feed_start": None}),
                 (HARBOR, {"drift_basis_override": "pending_inclusive"}), (HARBOR, {"drift_basis_override": None}),
                 (HARBOR, {"hidden": True}), (HARBOR, {"hidden": False}),
                 (CARD, {"credit_limit": "6000.00"}), (CARD, {"credit_limit": "-1.00"}),
                 (CARD, {"statement_close_day": 12}), (CARD, {"statement_close_day": None}),
                 ("assets.brokerage", {"investment_kind": "roth_ira"}),
                 ("assets.brokerage", {"investment_kind": "brokerage", "tax_treatment": "tax_free"}),
                 ("assets.brokerage", {"lot_method": "lifo"}),
                 ("assets.brokerage", {"holdings_source": "feed"}), ("assets.brokerage", {"balance_true_up": True}),
                 ("assets.brokerage", {"holdings_source": "manual"}),
                 ("assets.brokerage", {"feed_balance_is_cash": True}),
                 ("assets.brokerage", {"feed_cost_basis": "per_share"}),
                 ("liabilities.mortgage", {"secured_by_id": None}),
                 ("liabilities.mortgage", {"secured_by_id": self.home.accounts["assets.home"]}),
                 ("assets.savings", {"path": "assets.checking"}), ("assets.savings", {"path": "assets.rainy_day"}),
                 ("assets.savings", {"path": "assets.savings"})]
        return [self.change(path, body) for path, body in steps]

    def kinds(self) -> dict:
        """The group and the tax type that each kind of investment account sets."""
        schemas = json.loads((kit.CHECKOUT / "api" / "openapi.json").read_text())["components"]["schemas"]
        kind = schemas["AccountUpdate"]["properties"]["investment_kind"]["anyOf"][0]["enum"]
        path, found = self.account("assets.stock_plan"), {}
        for name in kind:
            self.home.call("PATCH", path, {"investment_kind": name})
            after = self.home.get(path)
            found[name] = {k: after[k] for k in ("investment_group", "tax_treatment")}
        return found

    # ---- reconcile ----

    def named(self) -> None:
        """Gives the rows the numbers they have on the synthetic account page."""
        key = lambda row, day: (day.isoformat(), row["payee"], row["amount"])  # noqa: E731
        shown = json.loads((record.FIXTURES / "Account" / "rows.json").read_text())["items"]
        numbers = {key(row, date.fromisoformat(row["date"])): row["id"] for row in shown}
        for row in self.home.rows():
            number = numbers.get(key(row, date.fromisoformat(row["date"]) + self.moved))
            if number:
                self.ids[row["id"]] = number

    def reconcile(self) -> dict:
        kept = {}
        for path in (HARBOR, "assets.checking", "assets.everyday_checking", "assets.savings", "liabilities.card"):
            if path not in self.home.accounts:
                continue
            read = f"{self.account(path)}/not-cleared"
            listed = self.home.get(read)
            days = {day: self.home.get(f"{read}?as_of={day}")["cleared_balance"]
                    for day in (self.home.ago(n) for n in range(46))}
            ids, asks = [item["transaction_id"] for item in listed["items"]], []

            def ask(balance: str, included: list[str], day: str | None = None, dry: bool = True, on: str = path) -> None:
                asks.append(self.ask(f"{self.account(on)}/reconcile", {
                    "as_of": day or listed["as_of"], "statement_balance": balance, "included_ids": included,
                    "dry_run": dry}))

            ask(listed["cleared_balance"].lstrip("-"), [])
            ask("1234.56", ids[:2])
            ask("1234.56", ids)
            ask("0", ids[-1:], self.home.ago(3))
            if path == HARBOR:
                ask("0", [], self.home.ago(-1))
                ask("0", ["00000000-0000-4000-8000-000000000000"])
            kept[path] = {"list": listed, "cleared_on": days, "asks": asks}
        savings = kept["assets.savings"]
        items = [item for item in savings["list"]["items"] if item["kind"] != "scheduled"]
        total = sum((Decimal(item["amount"]) for item in items), Decimal(savings["list"]["cleared_balance"]))
        for body in ({"statement_balance": str(total)}, {"statement_balance": "20.00"}):
            for dry in (True, False):
                left = {i["transaction_id"] for i in self.home.get(f"{self.account('assets.savings')}/not-cleared")["items"]}
                step = self.ask(f"{self.account('assets.savings')}/reconcile", {
                    "as_of": savings["list"]["as_of"], **body, "dry_run": dry,
                    "included_ids": [i["transaction_id"] for i in items if i["transaction_id"] in left]})
                savings.setdefault("done", []).append({**step, "after": self.home.get(self.account("assets.savings"))})
        return kept

    def cash(self) -> list[dict]:
        path = f"{self.account('assets.brokerage')}/reconcile"
        body = {"as_of": self.home.ago(0), "component": "cash", "basis": "posted"}
        return [self.ask(path, {**body, "statement_balance": amount, "dry_run": dry})
                for amount, dry in (("0.00", True), ("25.00", True), ("25.00", False), ("25.00", True))]

    # ---- merges ----

    def merges(self) -> dict:
        home = self.home
        for amount, line, days in (("700.00", "-100.00", 10), ("1400.00", "-200.00", 10), ("2100.00", "-325.00", 3)):
            pay = home.call("POST", "/transactions", {
                "account": "assets.checking", "category": "income.salary", "amount": amount, "date": home.ago(days),
                "payee": "Example Payroll", "status": "posted"})
            home.call("PUT", f"/transactions/{pay['id']}/split", {"lines": [
                {"category": "income.salary", "amount": str(Decimal(amount) - Decimal(line))},
                {"category": f"[{JOINT}]", "amount": line}]})
        rows = [("325.00", "Example Contribution", home.ago(1)), ("300.00", "Example Plan Contribution", home.ago(1))]
        done = serve.docker("exec", "-i", home.server.purser, "python", "-", json.dumps(rows), input=ROWS.encode())
        print(done.stdout.decode().strip())
        read = f"/merges?account={home.accounts[JOINT]}"
        before = home.get(read)[0]
        entries = {e["amount"]: {"transaction_id": e["transaction_id"], "line": e["line"]} for e in before["entries"]}
        found = {r["amount"]: r["transaction_id"] for r in before["rows"]}
        steps = []

        def merge(lines: list[str], wanted: list[str], dry: bool = True, **more: object) -> None:
            steps.append(self.ask("/merges", {
                "account": home.accounts[JOINT], "entries": [entries[f"{a}.0000"] for a in lines],
                "row_ids": [found[f"{a}.0000"] for a in wanted], "dry_run": dry, **more}))

        merge(["100"], ["300"])
        merge(["100", "200"], ["300"])
        merge(["100", "200"], ["300"], False)
        merge(["325"], ["325"])
        merge(["325"], ["325"], False, create_rule=True)
        return {"before": before, "steps": steps, "after": home.get(read)}

    # ---- closing and starting ----

    def endings(self) -> dict:
        def end(path: str, verb: str, body: dict | None) -> dict:
            before = self.home.get(self.account(path))
            step = self.ask(f"{self.account(path)}/{verb}", body)
            after = self.home.get(self.account(path))
            return {**step, "answer": step["answer"] if step["status"] >= 300 else None,
                    "before": before, "after": after}

        steps = [end(HARBOR, "close", {"adjustment_category": "expenses.nowhere"}), end(HARBOR, "close", {})]
        for path, body in (("assets.savings", {}), (JOINT, {}),
                           (JOINT, {"adjustment_category": "expenses.adjustments"}), ("assets.home", {}),
                           ("liabilities.mortgage", {}), ("assets.new_checking", {})):
            steps.append(end(path, "close", body))
            if steps[-1]["status"] < 300:
                steps.append(end(path, "reopen", None))
        return {"steps": steps}

    def starting(self) -> list[dict]:
        path = f"{self.account(HARBOR)}/starting-balance"
        return [self.ask(path, {"reset": again, "dry_run": dry})
                for again, dry in ((False, True), (False, False), (False, True), (True, True))]

    def run(self) -> None:
        self.home.recommend()
        self.named()
        self.write("cycle", {"harbor_card": self.home.get(f"{self.account(CARD)}/statement-cycle"),
                             "card": self.home.get(f"{self.account('liabilities.card')}/statement-cycle")})
        self.write("reconcile", self.reconcile())
        self.write("cash", self.cash())
        self.write("merges", self.merges())
        self.write("starting", self.starting())
        self.write("settings", self.settings())
        self.write("kinds", self.kinds())
        self.write("endings", self.endings())


if __name__ == "__main__":
    Recorder().run()
