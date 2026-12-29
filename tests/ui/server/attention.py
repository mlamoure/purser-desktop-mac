#!/usr/bin/env python3
"""Records what the synthetic mode's Needs Attention page shows: one item of every type.

    scripts/serve up --profile review && python3 tests/ui/server/attention.py

It adds the types the review household lacks to the running review server (possible transfers, two
bills that fit two bank rows, a split entry and its row, category rules, a bank sign change, a bank
login, a closed rule target, an old price), reads the page's answers and the answer to each
decision, and writes them to `Fixtures/Attention/`. Run it on a freshly started server; stop that
server afterwards, because its decisions are made. Everything is synthetic.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from datetime import date as Day
from datetime import timedelta
from decimal import Decimal

sys.dont_write_bytecode = True
import check  # noqa: E402
import kit  # noqa: E402
import serve  # noqa: E402

FIXTURES = kit.FIXTURES

# Runs inside the server's container, for what only a bank feed can write.
INSIDE = r'''
import json, sys, uuid
from datetime import timedelta
from decimal import Decimal
from sqlalchemy import select, text
from purser import audit, clock, crypto, db, ledger, matching, split_backing, splits, suggestions, transfers
from purser.core import ledger as core
from purser.models import Account, Connection, RawFetch, Transaction

today = clock.ledger_today()
S = db.get_sessionmaker()

def feed_row(session, account, amount, payee, days_ago, category="expenses.uncategorized", text=None):
    conn = Connection(provider="simplefin", status="disabled")
    session.add(conn); session.flush()
    fetch = RawFetch(connection_id=conn.id, content_hash=uuid.uuid4().hex, payload_enc=crypto.encrypt("{}"))
    session.add(fetch); session.flush()
    return ledger.create_flat_transaction(
        session, account_ref=account, category_ref=category, amount=Decimal(amount),
        date=today - timedelta(days=days_ago), payee_name=payee, description=text or payee.upper(),
        requested_status=core.Status.POSTED, origin=core.Origin.IMPORT, token=None,
        source_fetch_id=fetch.id, content_hash=uuid.uuid4().hex)

with S() as s:
    if s.scalar(select(Account).where(Account.path == "expenses.uncategorized")) is None:
        s.add(Account(name="Uncategorized", type="category_expense", is_virtual=True, path="expenses.uncategorized"))
        s.commit()
    # A possible transfer: nothing in the texts says so.
    feed_row(s, "assets.checking", "-250.00", "Example Online Debit", 2)
    feed_row(s, "assets.savings", "250.00", "Example Credit Received", 1)
    transfers.auto_link_pass(s); transfers.sync_candidate_suggestions(s)
    s.commit()
    # A payee whose last purchase was split.
    feed_row(s, "assets.checking", "-120.00", "Example Warehouse", 1, "expenses.food.groceries")
    print("splits", splits.sync_split_suggestions(s))
    s.commit()
    # A bank row that equals one split entry, and one that equals two.
    feed_row(s, "assets.joint_checking", "325.00", "Example Contribution", 1, "income.salary")
    feed_row(s, "assets.joint_checking", "300.00", "Example Plan Contribution", 1, "income.salary")
    s.commit()
    print("backing", split_backing.sync_cards(s))
    s.commit()
    # No category.
    feed_row(s, "liabilities.card", "-33.00", "Example Kiosk", 2)
    s.commit()
    # Two bills that both fit two bank rows.
    expected = [uuid.UUID(i) for i in sys.argv[1:3]]
    posted = [feed_row(s, "assets.checking", "-100.00", p, 0).id for p in ("North Utility Bank", "North Electric Online")]
    s.flush()
    for e, p in zip(expected, posted, strict=True):
        matching.propose_pair(s, expected=matching._load_tx(s, e), posted=matching._load_tx(s, p),
                              reason="ambiguous", actor_token_id=None, via="test")
    s.commit()
    # The bank sent three rows again with the opposite sign.
    card = s.scalars(select(Account).where(Account.path == "liabilities.card")).one()
    suggestions.record_sign_change(s, account=card, original_hashes=["synthetic-1", "synthetic-2", "synthetic-3"], pairs=[
        {"date": (today - timedelta(days=n)).isoformat(), "was": "-125.0000", "now": "125.0000",
         "original_id": str(uuid.uuid4()), "outcome": "skipped"} for n in (3, 2, 1)])
    # A bank login that needs the person, in its connection's latest fetch and in the sync's record.
    login = Connection(provider="simplefin", status="active"); s.add(login); s.flush()
    s.add(RawFetch(connection_id=login.id, content_hash=uuid.uuid4().hex, payload_enc=crypto.encrypt(json.dumps({
        "connections": [{"conn_id": "EX-LOGIN-1", "name": "Example Credit Union", "org_id": "EX-ORG",
                         "org_name": "Example Credit Union", "org_url": "https://bank.example.com"}],
        "accounts": [], "errlist": [
            {"code": "con.auth", "msg": "Sign in again at the bank.", "conn_id": "EX-LOGIN-1"}]}))))
    audit.record(s, actor_token_id=None, action="connection.sync", entity_type="connection", entity_id=login.id,
                 after={"feed_health": {"logins": {"EX-LOGIN-1": {"institution": "Example Credit Union",
                        "code": "con.auth", "message": "Sign in again at the bank."}}}})
    s.commit()
'''


class Recorder:
    def __init__(self) -> None:
        self.server = serve.Server("review")
        info = self.server.info() or serve.fail("not running: scripts/serve up --profile review")
        self.device = check.Device(info)
        self.device.sign_in()
        self.today = Day.fromisoformat(self.get("/clock")["ledger_today"])
        self.answers: dict[str, object] = {}

    def ask(self, method: str, path: str, body: object = None) -> tuple[int, object]:
        data = None if body is None else json.dumps(body).encode()
        headers = {"Authorization": f"Bearer {self.device.access}", "Content-Type": "application/json"}
        status, _, raw = self.device.request(method, path, data, headers)
        return status, json.loads(raw or b"null")

    def call(self, method: str, path: str, body: object = None):
        status, answer = self.ask(method, path, body)
        if status >= 300:
            serve.fail(f"{method} {path} -> {status}: {json.dumps(answer)[:600]}")
        return answer

    def get(self, path: str):
        return self.call("GET", path)

    def ago(self, days: int) -> str:
        return (self.today - timedelta(days=days)).isoformat()

    # ---- what the household lacks ----

    def seed(self) -> None:
        make = lambda path, body: self.call("POST", path, body)  # noqa: E731
        old = make("/accounts", {"name": "Old Savings", "type": "savings", "path": "assets.old_savings"})
        make(f"/accounts/{old['id']}/close", {})
        rule = make("/rules", {"type": "categorize", "match_field": "payee", "match_mode": "contains",
                               "match_text": "example old transfer", "category_id": old["id"]})
        make(f"/rules/{rule['id']}/state", {"state": "active"})

        split = make("/transactions", {"account": "assets.checking", "category": "expenses.food.groceries",
                                       "amount": "-100.00", "date": self.ago(20), "payee": "Example Warehouse",
                                       "status": "posted"})
        self.call("PUT", f"/transactions/{split['id']}/split", {"lines": [
            {"category": "expenses.food.groceries", "amount": "-60.00"},
            {"category": "expenses.food.restaurants", "amount": "-40.00"}]})
        for amount, line, days in (("700.00", "-100.00", 10), ("1400.00", "-200.00", 10), ("2100.00", "-325.00", 3)):
            pay = make("/transactions", {"account": "assets.checking", "category": "income.salary", "amount": amount,
                                         "date": self.ago(days), "payee": "Example Payroll", "status": "posted"})
            rest = str(Decimal(amount) - Decimal(line))
            self.call("PUT", f"/transactions/{pay['id']}/split", {"lines": [
                {"category": "income.salary", "amount": rest},
                {"category": "[assets.joint_checking]", "amount": line}]})

        broker = make("/accounts", {"name": "Feed Brokerage", "type": "brokerage", "path": "assets.feed_brokerage"})
        for days in (30, 0):
            bought = make("/transactions", {"account": broker["path"], "category": "expenses.fees.other",
                                            "amount": "-200.00", "date": self.ago(days), "payee": "You Bought",
                                            "status": "posted"})
            self.call("PATCH", f"/transactions/{bought['id']}", {"securities_trade": True})

        fund = next(a for a in self.get("/accounts") if a["path"] == "assets.brokerage")
        make(f"/accounts/{fund['id']}/positions",
             {"symbol": "EXBND", "quantity": "4", "cost_basis": "100.00", "as_of": self.ago(60)})
        make("/prices", {"symbol": "EXBND", "date": self.ago(40), "close": "30.00"})

        bills = [make("/schedules", {"account": "assets.checking", "payee": payee, "amount": "-100.00",
                                     "category": "expenses.utilities.electric_gas", "once": True,
                                     "dtstart": self.today.isoformat(), "autopost_policy": "wait_for_match"})
                 for payee in ("North Utility", "North Electric")]
        expected = [self.get(f"/schedules/{bill['id']}")["instances"][0] for bill in bills]
        ids = [row.get("transaction_id") or row["id"] for row in expected]
        done = serve.docker("exec", "-i", self.server.purser, "python", "-", *ids, input=INSIDE.encode())
        print(done.stdout.decode())


    # ---- what the page reads ----

    def reads(self) -> None:
        kinds = [k["kind"] for t in self.get("/attention/summary")["types"] for k in t["kinds"]]
        paths = ["/attention/summary", "/matching/unmatched?direction=expected", "/transactions/review-summary",
                 "/matching/auto-confirmed", "/suggestions/attached-automatically", "/connections/inventory",
                 "/rules", "/merges", "/holdings/portfolio", "/matching/proposed",
                 "/accounts?include_hidden=true&include_closed=true"]
        paths += [f"/suggestions?kind={kind}&limit=25&sort=oldest" for kind in kinds]
        for path in paths:
            self.keep(path)
        cards = {kind: self.answers[f"/suggestions?kind={kind}&limit=25&sort=oldest"] for kind in kinds}
        for card in [c for some in cards.values() for c in some]:
            self.keep(f"/suggestions/{card['id']}")
            if card["draft"].get("reason") == "ambiguous":
                self.keep(f"/matching/competing-proposal/{card['id']}")
        for row in self.answers["/matching/unmatched?direction=expected"]:
            if row["attention"]:
                self.keep(f"/expected/{row['transaction_id']}")
                self.keep(f"/expected/{row['transaction_id']}/candidates")
        pair, backing = cards["transfer_pair"][0]["draft"], cards["split_backing"][0]["draft"]
        for ids in ([pair["outgoing_id"], pair["incoming_id"]],
                    [backing["split_transaction_id"], *(r["id"] for r in backing["rows"])]):
            for counts in (False, True):
                self.answers[f"/matching/link-preview {ids[0]} {counts}"] = self.call(
                    "POST", "/matching/link-preview", {"transaction_ids": ids, "counts": counts})

    def keep(self, path: str) -> None:
        self.answers[path] = self.get(path)

    # ---- what the server answers to each decision ----

    def decisions(self) -> None:
        def decide(card, **more):
            answer = self.call("POST", f"/suggestions/{card['id']}/decide", {"decision": "accept", "reject_scope": "exact", **more})
            self.answers[f"POST /suggestions/{card['id']}/decide"] = answer
            return answer

        lists = {k.split("kind=")[1].split("&")[0]: v for k, v in self.answers.items() if k.startswith("/suggestions?kind=")}
        pair = [c for c in lists["match"] if c["draft"].get("reason") == "ambiguous"]
        def rows(card):
            return [self.get(f"/transactions/{card['draft'][k]}") for k in ("expected_id", "posted_id")]

        for card in lists["match"]:
            if card in pair:
                continue
            before = rows(card)
            decide(card)
            undone = self.call("POST", f"/suggestions/{card['id']}/undo")
            print("  rows after Confirm and Undo:", self.changed(before, rows(card)))
            print("undo", card["draft"]["label"], "same card" if undone["id"] == card["id"] else "a new card",
                  self.same(card, undone))
            self.answers[f"POST /suggestions/{card['id']}/undo"] = undone
            self.call("POST", f"/suggestions/{undone['id']}/decide", {"decision": "reject", "reject_scope": "exact"})
            again = self.call("POST", f"/suggestions/{undone['id']}/undo")
            print("  rows after Not this one and Undo:", self.changed(before, rows(card)))
            print("  after Not this one", "same card" if again["id"] == undone["id"] else "a new card", self.same(card, again))
        other = self.answers[f"/matching/competing-proposal/{pair[0]['id']}"]
        before = [rows(c) for c in pair]
        both = self.call("POST", "/matching/confirm-proposals", {
            "suggestion_ids": [pair[0]["id"], other["suggestion_id"]],
            "match_ids": [other["source_match_id"], other["match_id"]], "swapped": False})
        self.answers["POST /matching/confirm-proposals"] = both
        self.call("POST", "/matching/undo-proposals", {"match_ids": [m["id"] for m in both]})
        print("  rows after both and Undo:", [self.changed(b, rows(c)) for b, c in zip(before, pair, strict=True)])
        print("both undone", len([c for c in self.get("/suggestions?kind=match&limit=25") if "North" in c["draft"]["label"]]))
        self.call("POST", "/attention/dismiss", {"kind": "uncategorized_other", "decision": "snooze"})
        restored = self.call("POST", "/attention/dismiss", {"kind": "uncategorized_other", "decision": "restore"})
        print("restored", restored)
        # Undo of an accepted one unmerges it and keeps the card rejected, so only a rejected one is tried.
        backing = lists["split_backing"][0]
        ids = [backing["draft"]["split_transaction_id"], *(r["id"] for r in backing["draft"]["rows"])]
        before = [self.get(f"/transactions/{i}") for i in ids]
        self.call("POST", f"/suggestions/{backing['id']}/decide", {"decision": "reject", "reject_scope": "exact"})
        back = self.call("POST", f"/suggestions/{backing['id']}/undo")
        print("split entry", "same card" if back["id"] == backing["id"] else "a new card",
              self.changed(before, [self.get(f"/transactions/{i}") for i in ids]))
        for kind in ("transfer_pair", "split_backing", "split", "trade_rule", "sign_change"):
            for card in lists[kind]:
                decide(card)
        decide(lists["schedule"][0])
        snoozed = self.call("POST", f"/suggestions/{lists['schedule'][1]['id']}/decide", {"decision": "snooze", "reject_scope": "exact"})
        print("undo of a snooze", self.ask("POST", f"/suggestions/{lists['schedule'][1]['id']}/undo"))
        self.answers["POST snooze"] = snoozed
        late = next(r for r in self.answers["/matching/unmatched?direction=expected"] if r["attention"] == "late_bill")
        self.answers["POST /expected/remind"] = self.call("POST", f"/expected/{late['transaction_id']}/remind")
        self.answers["POST /expected/reschedule"] = self.call(
            "POST", f"/expected/{late['transaction_id']}/reschedule", {"date": self.today.isoformat()})
        self.answers["POST /expected/skip"] = self.call("POST", f"/expected/{late['transaction_id']}/skip")
        self.answers["409 /expected/skip"] = self.ask("POST", f"/expected/{late['transaction_id']}/skip")[1]
        self.answers["422 /attention/dismiss"] = self.ask("POST", "/attention/dismiss", {
            "kind": "recommended_schedules", "decision": "reject", "confirm_count": 40})[1]
        self.answers["POST /prices"] = self.call("POST", "/prices", {"symbol": "EXBND", "date": self.today.isoformat(), "close": "31.25"})

    @classmethod
    def changed(cls, before, after) -> str:
        """What of the transactions an undo does not bring back, but for who wrote them and when."""
        found: list[str] = []

        def walk(b, a, at: str) -> None:
            if isinstance(b, dict) and isinstance(a, dict):
                for k in sorted(set(b) | set(a)):
                    if k not in ("created_at", "created_by") and not (k == "id" and ".postings" in at):
                        walk(b.get(k), a.get(k), f"{at}.{k}")
            elif isinstance(b, list) and isinstance(a, list) and len(b) == len(a):
                for n, (x, y) in enumerate(zip(b, a, strict=True)):
                    walk(x, y, f"{at}[{n}]")
            elif b != a:
                found.append(f"{at} {json.dumps(b)[:60]} -> {json.dumps(a)[:60]}")

        walk(before, after, "")
        return "differ in " + "; ".join(found) if found else "are as they were"

    @staticmethod
    def same(before, after) -> str:
        """What of a card an undo does not bring back."""
        keys = [k for k in before if before[k] != after.get(k)] + [
            f"draft.{k}" for k in before["draft"] if before["draft"][k] != after["draft"].get(k)]
        return "differs in " + ", ".join(keys) if keys else "is as it was"

    # ---- writing ----

    def write(self) -> None:
        """The accounts keep the ids, and the ledger the day, of the fixtures `record.py` made."""
        text = json.dumps(self.answers, ensure_ascii=False)
        kept = {a["path"]: a["id"] for a in json.loads((FIXTURES / "accounts.json").read_text())}
        for account in self.get("/accounts?include_hidden=true&include_closed=true"):
            if account["path"] in kept:
                text = text.replace(account["id"], kept[account["path"]])
        moved = Day.fromisoformat(json.loads((FIXTURES / "clock.json").read_text())["ledger_today"]) - self.today
        text = re.sub(r"\b20\d\d-\d\d-\d\d(?=[\"T ,.])",
                      lambda day: (Day.fromisoformat(day.group()) + moved).isoformat(), text)
        (FIXTURES / "Attention").mkdir(exist_ok=True)
        lines = ",\n".join(f"{json.dumps(k)}:{json.dumps(v, ensure_ascii=False, separators=(',', ':'))}"
                           for k, v in json.loads(text).items())
        (FIXTURES / "Attention" / "household.json").write_text("{" + lines + "}\n")
        print(f"household.json  {len(text) // 1024} KB, dates moved by {moved.days} day(s)")


def main() -> None:
    recorder = Recorder()
    recorder.seed()
    recorder.reads()
    recorder.decisions()
    recorder.write()


if __name__ == "__main__":
    main()
