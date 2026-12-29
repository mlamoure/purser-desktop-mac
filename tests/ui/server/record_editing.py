#!/usr/bin/env python3
"""Records what the account page's changes do to its rows, and the account page with them.

    scripts/serve down --profile review; scripts/serve up --profile review
    python3 tests/ui/server/record_editing.py

It gives Harbor Checking (registers.py) what a person decides about: two recommended matches, a
recommended transfer and a recommended split. record_account.py then records the page. After that it
makes one change of every kind, with the bodies the app sends, and keeps each answer and what the
rows are afterwards: `Fixtures/AccountEditing/changes.json`. Synthetic mode plays that back and
refuses any other body. Run it on a freshly started server and stop that server afterwards.
"""

from __future__ import annotations

import json
import sys
import urllib.error
import urllib.request
import uuid
from datetime import date, timedelta

sys.dont_write_bytecode = True
import record_account as account  # noqa: E402
import registers  # noqa: E402
import seed  # noqa: E402
import serve  # noqa: E402

HARBOR = registers.CHECKING
FOLDER = account.record.FIXTURES / "AccountEditing"
# A change moves the balance of every later row, which is not what is recorded.
NOT_KEPT = ("balance",)

INSIDE = r'''
import json, sys, uuid
from datetime import date
from decimal import Decimal
from sqlalchemy import select
from purser import crypto, db, ledger, splits, transfers
from purser.core import ledger as core
from purser.models import Connection, RawFetch
with db.get_sessionmaker()() as s:
    bank = s.scalars(select(Connection).where(Connection.provider == "simplefin")).first()
    raw = RawFetch(connection_id=bank.id, content_hash=uuid.uuid4().hex, payload_enc=crypto.encrypt_json({"accounts": []}))
    s.add(raw); s.flush()
    for path, day, payee, category, amount, text in json.loads(sys.argv[1]):
        ledger.create_flat_transaction(
            s, account_ref=path, category_ref=category, amount=Decimal(amount), date=date.fromisoformat(day),
            payee_name=payee, description=text, requested_status=core.Status.POSTED, origin=core.Origin.IMPORT,
            token=None, source_fetch_id=raw.id, content_hash=uuid.uuid4().hex)
    s.commit()
    transfers.auto_link_pass(s); transfers.sync_candidate_suggestions(s); s.commit()
    print("splits", splits.sync_split_suggestions(s)); s.commit()
'''


class Household:
    """The running review server, as its web app talks to it."""

    def __init__(self) -> None:
        self.server = serve.Server("review")
        info = self.server.info() or serve.fail("not running: scripts/serve up --profile review")
        self.client = seed.Client(info["web"])
        self.client.call("POST", "/auth/login", {"email": seed.ADMIN_EMAIL, "password": seed.ADMIN_PASSWORD})
        self.today = date.fromisoformat(self.get("/clock")["ledger_today"])
        self.accounts = {a["path"]: a["id"] for a in self.get("/accounts?include_closed=true")}

    def ask(self, method: str, path: str, body: object = None) -> tuple[int, object]:
        request = urllib.request.Request(
            self.client.base + path, None if body is None else json.dumps(body).encode(), method=method,
            headers={"Content-Type": "application/json"})
        try:
            with self.client.opener.open(request) as answer:
                return answer.status, json.loads(answer.read() or b"null")
        except urllib.error.HTTPError as refusal:
            return refusal.code, json.loads(refusal.read() or b"null")

    def call(self, method: str, path: str, body: object = None):
        status, answer = self.ask(method, path, body)
        if status >= 300:
            serve.fail(f"{method} {path} -> {status}: {json.dumps(answer)[:600]}")
        return answer

    def get(self, path: str):
        return self.call("GET", path)

    def ago(self, days: int) -> str:
        return (self.today - timedelta(days=days)).isoformat()

    def rows(self, path: str = HARBOR) -> list[dict]:
        return self.get(f"/transactions?account={self.accounts[path]}&limit=200{account.EVERY}")["items"]

    # ---- what a person decides about ----

    def recommend(self) -> None:
        """Two matches, a transfer and a split, none of them decided."""
        before = self.call("POST", "/transactions", {
            "account": HARBOR, "category": "expenses.food.groceries", "amount": "-100.00", "date": self.ago(33),
            "payee": "Example Warehouse", "status": "posted"})
        self.call("PUT", f"/transactions/{before['id']}/split", {"lines": [
            {"category": "expenses.food.groceries", "amount": "-60.00"},
            {"category": "expenses.shopping", "amount": "-40.00"}]})
        for name, payee, amount, category in (
                ("Workshop", "Cedar Workshops", "-64.00", "expenses.education"),
                ("Book club", "Trey Research Books", "-24.00", "expenses.shopping")):
            self.call("POST", "/schedules", {
                "account": HARBOR, "name": name, "payee": payee, "amount": amount, "category": category,
                "once": True, "dtstart": self.ago(0), "autopost_policy": "wait_for_match"})
        rows = [
            (HARBOR, self.ago(1), "Example Warehouse", "expenses.food.groceries", "-120.00", "EXAMPLE WAREHOUSE 7"),
            (HARBOR, self.ago(2), "Example Online Debit", "expenses.uncategorized", "-250.00", "ONLINE DEBIT"),
            ("assets.savings", self.ago(1), "Example Credit Received", "expenses.uncategorized", "250.00", "CREDIT"),
            (HARBOR, self.ago(1), None, "expenses.uncategorized", "-64.00", "CDR 0042"),
            (HARBOR, self.ago(1), None, "expenses.uncategorized", "-24.00", "TRB 0043"),
        ]
        done = serve.docker("exec", "-i", self.server.purser, "python", "-", json.dumps(rows), input=INSIDE.encode())
        print(done.stdout.decode().strip())
        self.call("POST", "/matching/run")


class Recorder:
    def __init__(self, home: Household) -> None:
        self.home = home
        self.steps: list[dict] = []
        self.before = {row["id"]: row for row in home.rows()}

    def find(self, text: str, status: str | None = None) -> dict:
        return next(row for row in self.home.rows()
                    if text in (row["payee"] or row["description"] or "") and status in (None, row["status"]))

    def step(self, name: str, method: str, path: str, body: object = None, reads: tuple[str, ...] = ()) -> dict:
        """Makes one change and keeps its answer, the rows it changed and what is read after it."""
        status, answer = self.home.ask(method, path, body)
        rows = self.home.rows()
        after = {row["id"]: row for row in rows}
        kept = lambda row: {k: v for k, v in (row or {}).items() if k not in NOT_KEPT}  # noqa: E731
        changed = [{"row": row, "after": rows[place - 1]["id"] if place else None}
                   for place, row in enumerate(rows) if kept(row) != kept(self.before.get(row["id"]))]
        gone = [row for row in self.before if row not in after]
        self.before = after
        self.steps.append({
            "name": name, "method": method, "path": path, "body": body, "status": status, "answer": answer,
            "rows": changed, "gone": gone, "reads": {read: self.home.get(read) for read in reads}})
        print(f"{status} {name}: {len(changed)} changed, {len(gone)} gone"
              + ("" if status < 300 else f"  {json.dumps(answer)[:300]}"))
        return answer

    def record(self) -> dict:
        home, step = self.home, self.step
        proposed = [m for m in home.get("/matching/proposed") if m["posted_id"] in self.before]
        cards = [row for row in self.before.values() if row["split_card_id"] or row["split_card"]]
        pairs = [row for row in self.before.values() if row["transfer_card"]]
        print(f"{len(proposed)} matches, {len(cards)} splits, {len(pairs)} transfers")
        start: dict[str, object] = {}

        def read(path: str) -> None:
            start[path] = home.get(path)

        read("/categorize/status")
        start["/matching/proposed"] = proposed

        step("add", "POST", "/transactions", {
            "account": HARBOR, "category": "expenses.food.coffee", "amount": "-4.75", "date": home.ago(0),
            "status": "pending", "payee": "Fourth Coffee"})
        ahead = (home.today + timedelta(days=6)).isoformat()
        step("add ahead", "POST", "/transactions", {
            "account": HARBOR, "category": "expenses.shopping", "amount": "-30.00", "date": ahead,
            "status": "expected", "payee": "Wide World Importers"})
        step("add transfer", "POST", "/transactions/transfer", {
            "from_account": HARBOR, "to_account": "assets.savings", "amount": "25.00", "date": home.ago(0),
            "status": "pending"})

        hardware = self.find("Wingtip Hardware")["id"]
        step("memo and amount", "PATCH", f"/transactions/{hardware}",
             {"amount": "-39.40", "account": HARBOR, "memo": "Paint"})
        step("no category", "PATCH", f"/transactions/{hardware}", {"category": "expenses.gone", "account": HARBOR})

        coffee = self.find("Contoso Coffee")["id"]
        step("posted memo", "PUT", f"/transactions/{coffee}/memo", {"memo": "With Kim"})
        edit = {"account": HARBOR, "amount": "-7.45"}
        preview = step("preview", "POST", f"/transactions/{coffee}/edit-preview", edit)
        step("apply", "POST", f"/transactions/{coffee}/edit-apply", {
            **edit, "preview_token": preview["preview_token"], "retry_key": str(uuid.uuid4()),
            "remove_matches": bool(preview.get("remove_matches"))})

        stand = self.find("UNKNOWN STAND")["id"]
        step("posted category", "PATCH", f"/transactions/{stand}",
             {"category": "expenses.food.restaurants", "account": HARBOR})

        grocer = self.find("Northwind Grocers")["id"]
        step("split", "PUT", f"/transactions/{grocer}/split", {"dry_run": False, "lines": [
            {"category": "expenses.food.groceries", "amount": "-50.00", "backing_ids": []},
            {"category": "expenses.shopping", "amount": "-20.00", "backing_ids": []},
            {"category": "expenses.food.coffee", "amount": "-14.12", "backing_ids": []}]},
             reads=(f"/transactions/{grocer}",))
        step("remove split", "DELETE", f"/transactions/{grocer}/split")

        payroll = next(row for row in self.before.values() if row["split_lines"] == 3 and "Payroll" in (row["payee"] or ""))
        read(f"/transactions/{payroll['id']}")
        read(f"/transactions/{payroll['id']}/split/candidates?account=assets.savings&amount=200")

        confirmed, rejected = (next(m for m in proposed if m["schedule_name"] == name)
                               for name in ("Workshop", "Book club"))
        step("confirm match", "POST", f"/matching/{confirmed['id']}/confirm")
        step("reject match", "POST", f"/matching/{rejected['id']}/reject")

        for row in cards:
            card = row["split_card_id"] or row["split_card"]["id"]
            read(f"/suggestions/{card}")
            step("accept split", "POST", f"/suggestions/{card}/decide", {"decision": "accept", "reject_scope": "exact"})
        for row in pairs[:1]:
            pair = row["transfer_card"]
            read(f"/matching/transfer-candidates?transaction={row['id']}")
            ids = [pair["outgoing_id"], pair["incoming_id"]]
            for counts in (False, True):
                start[f"/matching/link-preview {counts}"] = {
                    "ids": ids, "answer": home.call("POST", "/matching/link-preview", {"transaction_ids": ids, "counts": counts})}
            step("link transfer", "POST", "/matching/confirm-transfer",
                 {"outgoing_id": ids[0], "incoming_id": ids[1], "create_rule": False})

        fuel = self.find("Fabrikam Fuel", "posted")["id"]
        step("void", "POST", f"/transactions/{fuel}/void", {"dry_run": False, "note": "Listed twice"})
        step("restore", "POST", f"/transactions/{fuel}/restore")
        step("delete", "POST", f"/transactions/{self.find('Coho Vineyard')['id']}/void")
        step("post", "POST", f"/transactions/{self.find('Alder Studio Rentals', 'pending')['id']}/post")

        lessons = [row for row in self.home.rows() if row["status"] == "expected" and row["payee"] == "Birch Music School"]
        first, last = sorted(lessons, key=lambda row: row["date"])[:2]
        step("override", "PATCH", f"/transactions/{last['id']}", {"amount": "-90.00", "account": HARBOR})
        step("skip", "POST", f"/expected/{last['id']}/skip")
        step("enter", "POST", f"/expected/{first['id']}/enter")
        return {"start": start, "steps": self.steps}


def main() -> None:
    home = Household()
    home.recommend()
    write = account.main()
    write("changes", Recorder(home).record(), FOLDER)


if __name__ == "__main__":
    main()
