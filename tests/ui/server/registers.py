"""The review household's registers in every state: a checking account and a card whose bank reports
a balance, a closed account and an empty one. household.py runs this as its last stage.

A bank's report and its rows come only from a provider, so those are written inside the server's
container, with the server's own code. Everything else goes through the API. All of it is synthetic.
"""

import json
import subprocess
from datetime import date as Day, timedelta

CHECKING, CARD = "assets.harbor_checking", "liabilities.harbor_card"

# Runs in the container. Reads {"today", "accounts": [{…, "rows": [[days ago, payee, category,
# amount, status, bank text]]}]}.
FEED = """
import json, sys, uuid
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from purser import crypto, db, ledger
from purser.core import ledger as core
from purser.models import Connection, RawFetch
plan = json.loads(sys.argv[1])
today = date.fromisoformat(plan["today"])
with db.get_sessionmaker().begin() as session:
    bank = Connection(provider="simplefin", status="active", last_fetch_at=datetime.now(timezone.utc),
                      backfill_complete=True)
    session.add(bank)
    session.flush()
    raw = RawFetch(connection_id=bank.id, content_hash=uuid.uuid4().hex, payload_enc=crypto.encrypt_json({
        "accounts": [{"id": a["external"], "name": a["name"], "currency": "USD", "balance": a["bank"],
                      "available-balance": a["available"],
                      "balance-date": int(datetime.now(timezone.utc).timestamp())}
                     for a in plan["accounts"]]}))
    session.add(raw)
    session.flush()
    for a in plan["accounts"]:
        ledger.create_account(session, name=a["name"], type_=a["type"], path=a["path"], connection_id=bank.id,
                              external_id=a["external"], actor_token_id=None)
        for ago, payee, category, amount, status, text in a["rows"]:
            ledger.create_flat_transaction(
                session, account_ref=a["path"], category_ref=category, amount=Decimal(amount),
                date=today - timedelta(days=ago), payee_name=payee, description=text,
                requested_status=core.Status(status), origin=core.Origin.IMPORT, token=None,
                source_fetch_id=raw.id, content_hash=uuid.uuid4().hex)
"""


def rows(kinds: list[tuple[str, str, str, str]], first: int, step: int, count: int) -> list[list]:
    return [[first + step * i, payee, category, amount, "posted", text]
            for i in range(count) for payee, category, amount, text in [kinds[i % len(kinds)]]]


def seed(session, container: str, today: Day) -> None:
    everyday = [
        ("Northwind Grocers", "expenses.food.groceries", "-84.1200", "NORTHWIND GROCERS 0114"),
        ("Contoso Coffee", "expenses.food.coffee", "-6.4500", "POS 4417 CONTOSO COFFEE"),
        ("Fabrikam Fuel", "expenses.auto.fuel", "-41.8000", "FABRIKAM FUEL 22"),
        ("Lucerne Utilities", "expenses.utilities.electric_gas", "-118.3000", "LUCERNE UTIL AUTOPAY"),
        ("Example Corp Payroll", "income.salary", "2150.0000", "EXAMPLE CORP PAYROLL PPD"),
        ("Proseware Pharmacy", "expenses.medical.pharmacy", "-19.9500", "PROSEWARE RX 881"),
    ]
    checking = rows(everyday, 4, 2, 46) + [
        [1, "Tailspin Transit", "expenses.travel", "-2.9000", "pending", "PENDING TAILSPIN"],
        [3, None, "expenses.uncategorized", "-27.5000", "posted", "SQ *UNKNOWN STAND 9"],
        [6, "Example Corp Payroll", "income.salary", "1900.0000", "posted", "EXAMPLE CORP PAYROLL BONUS"],
        [8, "Example Bank Notice", "expenses.uncategorized", "-1.0000", "posted", "NOTICE ONLY"],
    ]
    card = rows(everyday[:3], 2, 3, 24)
    plan = {"today": today.isoformat(), "accounts": [
        {"name": "Harbor Checking", "type": "checking", "path": CHECKING, "external": "SYNTHETIC-1",
         "bank": "14777.4900", "available": "14774.5900", "rows": checking},
        {"name": "Harbor Card", "type": "credit_card", "path": CARD, "external": "SYNTHETIC-2",
         "bank": "-1058.9600", "available": "3941.0400", "rows": card},
    ]}
    done = subprocess.run(["docker", "exec", "-i", container, "python", "-c", FEED, json.dumps(plan)],
                          capture_output=True, text=True)
    assert done.returncode == 0, done.stderr[-1500:]
    ids = {a["path"]: a["id"] for a in session.json("GET", "/accounts")}
    session.json("PATCH", f"/accounts/{ids[CHECKING]}", {"min_balance": "500.00"})
    session.json("PATCH", f"/accounts/{ids[CARD]}", {"credit_limit": "5000.00", "statement_close_day": 21})

    def find(payee: str, amount: str) -> dict:
        page = session.json("GET", f"/transactions?account={CHECKING}&limit=200&status=posted&status=pending")
        return next(t for t in page["items"]
                    if payee in (t["payee"] or t["description"] or "") and t["amount"] == amount)

    # Entered by hand: the bank has not sent them.
    for ago, payee, category, amount, memo in [
            (0, "Alder Studio Rentals", "expenses.housing.rent", "-912.50", "January"),
            (2, "Coho Vineyard", "expenses.food.restaurants", "-64.20", None),
            (12, "Wingtip Hardware", "expenses.home.improvement", "-38.40", "Paint and brushes")]:
        session.json("POST", "/transactions", {
            "account": CHECKING, "category": category, "amount": amount, "payee": payee, "memo": memo,
            "date": (today - timedelta(days=ago)).isoformat()})
    # Posted by hand, on an account the bank feeds: the one kind this release lets a person mark cleared.
    session.json("POST", "/transactions", {
        "account": CHECKING, "category": "expenses.shopping", "amount": "-52.00", "status": "posted",
        "payee": "Adventure Works Outfitters", "date": (today - timedelta(days=7)).isoformat()})
    session.json("PUT", f"/transactions/{find('Example Corp Payroll', '1900.0000')['id']}/split", {"lines": [
        {"category": "income.salary", "amount": "2600.00", "memo": "Gross"},
        {"category": "expenses.government.taxes", "amount": "-500.00"},
        {"category": "[assets.savings]", "amount": "-200.00"}]})
    session.json("POST", f"/transactions/{find('Example Bank Notice', '-1.0000')['id']}/void",
                 {"note": "The bank listed it for information only"})
    session.json("POST", "/transactions/transfer", {
        "from_account": CHECKING, "to_account": "assets.savings", "amount": "300.00",
        "date": (today - timedelta(days=5)).isoformat(), "memo": "Rent pot"})
    noted = find("Lucerne Utilities", "-118.3000")
    session.json("PATCH", f"/transactions/{noted['id']}", {"memo": "Heating"})
    session.json("PATCH", f"/transactions/{noted['id']}", {"category": "expenses.utilities"})
    session.json("POST", "/schedules", {
        "account": CHECKING, "name": "Music lessons", "payee": "Birch Music School", "amount": "-85.00",
        "category": "expenses.education", "rrule": "FREQ=MONTHLY",
        "dtstart": (today + timedelta(days=3)).isoformat()})

    closed = session.json("POST", "/accounts", {"name": "Old Savings", "type": "savings", "path": "assets.old_savings"})
    for ago, amount in ((90, "250.00"), (40, "-250.00")):
        session.json("POST", "/transactions", {
            "account": "assets.old_savings", "category": "income.interest", "amount": amount, "status": "posted",
            "payee": "Example Savings Bank", "date": (today - timedelta(days=ago)).isoformat()})
    # Its own request: a PATCH ignores "closed" without a word.
    session.json("POST", f"/accounts/{closed['id']}/close", {})
    session.json("POST", "/accounts", {"name": "New Checking", "type": "checking", "path": "assets.new_checking"})
