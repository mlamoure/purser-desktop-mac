#!/usr/bin/env python3
"""Records what a loan's and a property's page read and what their sheets change.

    scripts/serve down --profile review; scripts/serve up --profile review
    python3 tests/ui/server/record_loan_property.py

It gives the review household three more accounts: a line of credit with an adjustable rate, a loan
without terms and a car whose value is old. Then it reads every loan and property, asks the what-ifs
that the tests ask, and makes each change with the body the app sends. A change is taken back before
the next, so each one starts from the household as it was. Synthetic mode plays that back and refuses
any other body: `Fixtures/LoanProperty/`. Run it on a freshly started server and stop that server
afterwards.

Today becomes the day of `Fixtures/clock.json`. Every other day stays, because a payment is due on the
first of a month whatever today is; the two days must be in one month.
"""

from __future__ import annotations

import json
import sys
from datetime import date

sys.dont_write_bytecode = True
import record  # noqa: E402
import record_editing as editing  # noqa: E402
from record_account import EVERY  # noqa: E402
import serve  # noqa: E402

FOLDER = record.FIXTURES / "LoanProperty"
HOME, MORTGAGE = "assets.home", "liabilities.mortgage"
CREDIT, FAMILY, CAR = "liabilities.example_credit", "liabilities.family_loan", "assets.example_car"
PAGES = (HOME, MORTGAGE, CREDIT, FAMILY, CAR)
WHAT_IFS = {
    MORTGAGE: ("extra=100", "extra=200", "extra=200&once_amount=10000&once_on=2027-03-01&recast=false",
               "once_amount=10000&once_on=2027-03-01&recast=false",
               "once_amount=10000&once_on=2027-03-01&recast=true", "extra=0", "extra=-5"),
    CREDIT: ("extra=100", "rate=9.5", "extra=100&rate=9.5"),
}


class Recorder:
    def __init__(self) -> None:
        self.home = editing.Household()
        shown = json.loads((record.FIXTURES / "accounts.json").read_text())
        synthetic = {a["path"]: a["id"] for a in shown}
        day = json.loads((record.FIXTURES / "clock.json").read_text())["ledger_today"]
        if day[:7] != self.home.today.isoformat()[:7]:
            serve.fail("clock.json has a day of another month: run record.py first")
        self.names = {self.home.today.isoformat(): day}
        self.names |= {number: synthetic[path] for path, number in self.home.accounts.items() if path in synthetic}
        # Each seeding numbers the categories anew: what is recorded names those of categories.json.
        known = {c["path"]: c["id"] for c in json.loads((record.FIXTURES / "categories.json").read_text())}
        self.names |= {c["id"]: known[c["path"]] for c in self.home.get("/categories") if c["path"] in known}
        self.changes: list[dict] = []

    def write(self, name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":"))
        for old, new in self.names.items():
            text = text.replace(old, new)
        FOLDER.mkdir(exist_ok=True)
        (FOLDER / f"{name}.json").write_text(text + "\n")
        print(f"{FOLDER.name}/{name}.json  {len(text) // 1024} KB")

    # ---- the household ----

    def create(self) -> None:
        call, ago = self.home.call, self.home.ago
        for name, kind, path, more in (
                ("Example Credit Line", "loan", CREDIT, {}), ("Family Loan", "loan", FAMILY, {}),
                ("Example Car", "property", CAR, {
                    "asset_kind": "car", "acquired_on": "2023-05-12", "revalue_after_days": 90,
                    "asset_description": "Blue estate, winter tyres in the garage"})):
            made = call("POST", "/accounts", {"name": name, "type": kind, "path": path, "currency": "USD", **more})
            self.home.accounts[path] = made["id"]
        for path, day, amount, kind in ((CAR, "2023-05-12", "31000.00", "capital"),
                                        (CAR, ago(200), "-6500.00", "revaluation")):
            call("POST", f"{self.account(path)}/value-changes", {"as_of": day, "amount": amount, "kind": kind})
        call("PUT", f"{self.account(CREDIT)}/loan-terms", {
            "kind": "heloc", "original_amount": "60000.00", "started_on": "2024-02-01", "term_months": 120,
            "annual_rate": "7.25", "balloon_on": "2032-02-01", "interest_only_until": "2027-06-01", "adjustable": {
                "index": "Example Prime", "margin": "0.5", "first_change_on": "2025-02-01", "every_months": 12,
                "caps": {"first": "2", "each": "2", "lifetime": "5"}, "floor": "3"}})
        call("POST", f"{self.account(CREDIT)}/loan-terms/rates", {
            "effective_on": "2025-02-01", "annual_rate": "8", "note": "First change"})
        self.reconcile(CREDIT, "2024-02-01", "60000.00")
        self.reconcile(CREDIT, ago(20), "52400.00")
        self.reconcile(FAMILY, ago(300), "8000.00")
        self.reconcile(FAMILY, ago(30), "6500.00")

    def account(self, path: str) -> str:
        return f"/accounts/{self.home.accounts[path]}"

    def reconcile(self, path: str, day: str, amount: str) -> dict:
        return self.home.call("POST", f"{self.account(path)}/reconcile", {"as_of": day, "statement_balance": amount})

    # ---- reading ----

    def details(self) -> dict[str, dict]:
        return {path: self.home.get(self.account(path)) for path in PAGES}

    def reads(self) -> dict[str, object]:
        found = {}
        for path in PAGES:
            parts = ("equity",) if path.startswith("assets.") else ("loan-terms", "payoff")
            for part in parts:
                found[f"{self.account(path)}/{part}"] = self.home.get(f"{self.account(path)}/{part}")
        return found

    # ---- changing ----

    def change(self, method: str, path: str, body: object = None, undo=None) -> dict:
        """Makes one change, keeps what it left different, and takes it back."""
        details, reads = self.details(), self.reads()
        status, answer = self.home.ask(method, path, body)
        after, now = self.details(), self.reads()
        self.changes.append({
            "method": method, "path": path, "body": body, "status": status, "answer": answer,
            "accounts": {a["id"]: kept for p, a in after.items()
                         if (kept := {k: v for k, v in a.items() if v != details[p][k] and k != "bank_snapshot"})},
            "reads": {name: read for name, read in now.items() if read != reads[name]}})
        print(status, method, path.split("/", 3)[-1], json.dumps(body)[:90])
        if undo and status < 300:
            undo(answer)
            left = {name for name, read in self.reads().items() if read != reads[name]}
            if left:
                serve.fail(f"not taken back: {left}")
        return answer

    def take_back(self, entry: str):
        def undo(answer: dict) -> None:
            if answer.get(entry):
                self.home.call("POST", f"/value-changes/{answer[entry]}/reverse")
        return undo

    def values(self) -> None:
        today = self.home.ago(0)
        for path, amount, note in ((HOME, "470000", None), (HOME, "462500", None), (HOME, "470000", "Appraisal"),
                                   (MORTGAGE, "284000", None), (FAMILY, "6000", None), (CAR, "23000", None)):
            body = {"as_of": today, "statement_balance": amount, "basis": "posted", "component": "balance",
                    "dry_run": False, **({"note": note} if note else {})}
            self.change("POST", f"{self.account(path)}/reconcile", body, self.take_back("adjustment_tx_id"))
        for path, amount, kind in ((HOME, "2500", "revaluation"), (HOME, "5000", "capital"),
                                   (MORTGAGE, "-120.5", "revaluation"), (FAMILY, "-45", "revaluation")):
            self.change("POST", f"{self.account(path)}/value-changes", {"as_of": today, "amount": amount, "kind": kind},
                        self.take_back("transaction_id"))

    def terms(self) -> None:
        def put(path: str):
            before = self.home.get(f"{self.account(path)}/loan-terms")
            sent = {k: v for k, v in before.items() if k not in ("account_id", "initial_required_payment", "rates")}

            def undo(_answer: object = None) -> None:
                self.home.call("PUT", f"{self.account(path)}/loan-terms", sent)
                for rate in before["rates"][1:]:
                    self.home.call("POST", f"{self.account(path)}/loan-terms/rates", rate)
            return undo

        def drop(path: str):
            return lambda _answer: self.home.call("DELETE", f"{self.account(path)}/loan-terms")

        mortgage, credit, family = (f"{self.account(path)}/loan-terms" for path in (MORTGAGE, CREDIT, FAMILY))
        now = self.home.get(mortgage)
        whole = {
            "kind": "mortgage", "original_amount": "340000", "started_on": now["started_on"], "term_months": 360,
            "first_payment_on": now["first_payment_on"], "payment_frequency": "monthly", "required_payment": None,
            "interest_category_id": now["interest_category_id"], "interest_method": "monthly", "annual_rate": "3.25",
            "interest_only_until": None, "balloon_on": None, "adjustable": None}
        self.change("PUT", mortgage, {**whole, "required_payment": "1500"}, put(MORTGAGE))
        self.change("PUT", mortgage, {**whole, "original_amount": "0"})
        self.change("DELETE", mortgage, None, put(MORTGAGE))
        new = {"kind": "personal", "original_amount": "8000", "started_on": "2026-03-01", "term_months": 48,
               "payment_frequency": "monthly", "required_payment": None, "interest_category_id": None,
               "interest_method": "daily_simple", "annual_rate": "4.5", "interest_only_until": None,
               "balloon_on": None, "adjustable": None}
        self.change("PUT", family, new, drop(FAMILY))
        self.change("PUT", family, {**new, "adjustable": {
            "index": "Example Prime", "margin": None, "first_change_on": "2027-03-01", "every_months": 12,
            "caps": {"first": None, "each": None, "lifetime": None}, "floor": None}}, drop(FAMILY))
        rate = {"effective_on": "2026-02-01", "annual_rate": "8.75", "payment": None, "note": "Second change"}
        self.change("POST", f"{credit}/rates", rate,
                    lambda _: self.home.call("DELETE", f"{credit}/rates?effective_on=2026-02-01"))
        first = {"effective_on": "2025-02-01", "annual_rate": "8.5", "payment": None, "note": "First change"}
        self.change("POST", f"{credit}/rates", first, lambda _: self.home.call(
            "POST", f"{credit}/rates", {**first, "annual_rate": "8"}))
        self.change("DELETE", f"{credit}/rates?effective_on=2025-02-01", None, lambda _: self.home.call(
            "POST", f"{credit}/rates", {**first, "annual_rate": "8"}))

    def links(self) -> None:
        home, car = self.home.accounts[HOME], self.home.accounts[CAR]
        for loan, before, after in ((MORTGAGE, home, None), (FAMILY, None, home), (FAMILY, None, car),
                                    (CREDIT, None, home)):
            self.change("PATCH", self.account(loan), {"secured_by_id": after},
                        lambda _, loan=loan, before=before: self.home.call(
                            "PATCH", self.account(loan), {"secured_by_id": before}))

    def settings(self) -> None:
        for path, sent in ((HOME, {"asset_description": "Corner plot", "revalue_after_days": 180}),
                           (CAR, {"revalue_after_days": None})):
            asset = self.home.get(self.account(path))["asset"]
            body = {"asset_kind": asset["kind"], "acquired_on": asset["acquired_on"],
                    "asset_description": asset["description"], "revalue_after_days": asset["revalue_after_days"]}
            self.change("PATCH", self.account(path), {**body, **sent},
                        lambda _, path=path, body=body: self.home.call("PATCH", self.account(path), body))

    def disposals(self) -> None:
        today = self.home.ago(0)
        for path in (HOME, CAR):
            for dry in (True, False):
                for note in ({"note": "Sold"}, {}) if dry else ({},):
                    self.change("POST", f"{self.account(path)}/dispose", {"as_of": today, "dry_run": dry, **note})

    def run(self) -> None:
        self.create()
        details = self.details()
        answers = self.reads()
        for path, asked in WHAT_IFS.items():
            for query in asked:
                name = f"{self.account(path)}/payoff?{query}"
                status, answer = self.home.ask("GET", name)
                answers[name] = answer if status < 300 else {"refused": status, "body": answer}
        for path in PAGES:
            name = self.account(path)
            for length in ("3m", "1y"):
                chart = f"{name}/charts/balance?history={length}"
                answers[chart] = self.home.get(chart)
            number = self.home.accounts[path]
            answers[f"/transactions?account={number}"] = self.home.get(f"/transactions?account={number}&limit=200{EVERY}")
        listed = {a["path"]: a for a in self.home.get("/accounts?include_balances=true")}
        self.values()
        self.terms()
        self.links()
        self.settings()
        self.disposals()
        self.write("accounts", [{"listed": listed[path], "detail": details[path]} for path in PAGES])
        self.write("answers", answers)
        self.write("changes", self.changes)


if __name__ == "__main__":
    Recorder().run()
