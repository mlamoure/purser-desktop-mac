#!/usr/bin/env python3
"""Records what Import asks of the running review server, and the files it imports.

    PURSER_SERVER_REPO=<checkout of the server> \
        sh -c 'scripts/serve up --profile review && python3 tests/ui/server/record_import.py'

The Quicken file is made by the server's own test builder, so the reader reads it as it would a real
one. Every name, date and amount is invented. Each answer is kept with the file and the request it
belongs to, before and after that file's import. The accounts have the ids of Fixtures/accounts.json,
so record after `record.py`. It leaves that server with the imported rows: start a new one to record
again.
"""

from __future__ import annotations

import http.client
import json
import os
import re
import sqlite3
import subprocess
import sys
import tempfile
import uuid
from datetime import date, timedelta
from pathlib import Path

sys.dont_write_bytecode = True
import check  # noqa: E402
import record  # noqa: E402
import serve  # noqa: E402

FOLDER = record.FIXTURES / "Import"
SAVINGS, CARD, JOINT = "assets.savings", "liabilities.card", "assets.joint_checking"

HELD = {"Brokerage One", "Old Plan", "Brokerage Two"}
# A bank's own export: it names no account, and its dates read either way.
BANK = """Date,Payee,Amount
12/01/2026,Synthetic Employer,900.00
12/03/2026,Synthetic Grocer,-25.00
12/04/2026,Synthetic Cafe,-4.50
"""
# A layout the server does not know.
CARD_EXPORT = """When,Where,How Much,Remark
2026-12-02,Synthetic Hardware,-31.20,Paint
2026-12-05,Synthetic Books,-18.75,
"""
QIF = """!Account
NEveryday Checking
TBank
^
NHoliday Fund
TBank
^
NStore Card
TCCard
^
!Account
NEveryday Checking
TBank
^
!Type:Bank
D01/05/2016
T1500.00
PSynthetic Employer
LSalary
C*
^
D02/03/2016
T-42.10
PSynthetic Grocer
LGroceries
^
D03/09/2016
T-18.40
PSynthetic Cafe
LDining:Coffee
C*
^
D04/01/2016
T-200.00
PSynthetic Transfer
L[Holiday Fund]
C*
^
D05/02/2016
T-12.00
PSynthetic Kiosk
L???
C*
^
D06/11/2016
T-45.00
PSynthetic Toys
LBoard Games
C*
^
D12/20/2026
T-25.00
PSynthetic Check 102
LGifts
^
!Account
NHoliday Fund
TBank
^
!Type:Bank
D04/01/2016
T200.00
PSynthetic Transfer
L[Everyday Checking]
C*
^
!Account
NStore Card
TCCard
^
!Type:CCard
D05/03/2016
T64.10
PSynthetic Grocer
LGroceries
C*
^
D05/09/2016
T22.35
PSynthetic Books
LGifts
C*
^
D05/15/2016
T9.99
PSynthetic Cafe
LDining:Coffee
C*
^
"""


def store(repo: Path):
    """A new, empty file."""
    sys.path.insert(0, str(repo / "tests"))
    import quicken_investment_store  # the server's own

    return quicken_investment_store, quicken_investment_store.InvestmentStore(Path(tempfile.mkdtemp()) / "data")


def another() -> bytes:
    """A database, and none of Quicken's."""
    path = Path(tempfile.mkdtemp()) / "data"
    with sqlite3.connect(path) as db:
        db.execute("CREATE TABLE notes (text VARCHAR)")
    return path.read_bytes()


def members(repo: Path) -> bytes:
    """What a member imports: a checking account, and holdings a member may not enter."""
    kind, file = store(repo)
    checking, brokerage = file.add_account("Second Checking", "CHECKING"), file.add_account("Brokerage Two")
    fund = file.add_security("EXAMPLE BOND FUND", "EXB")
    dining = file.add_category("Dining", kind.EXPENSE)
    file.add_cash(checking, date(2018, 1, 2), "900", opening=True)
    file.add_cash(checking, date(2018, 2, 9), "-21.3", category=dining, payee="Synthetic Cafe")
    file.add_transfer(checking, brokerage, date(2018, 3, 1), "500")
    file.add_action(brokerage, fund, date(2018, 3, 5), kind.BUY, units="5", amount="-500")
    file.add_quote(fund, date(2018, 3, 28), "101")
    return file.close().read_bytes()


def quicken(repo: Path) -> bytes:
    """A few years of a household, with two investment accounts."""
    kind, file = store(repo)
    everyday = file.add_account("Everyday Checking", "CHECKING")
    joint = file.add_account("Joint Checking", "CHECKING")
    holiday = file.add_account("Holiday Savings", "SAVINGS")
    old = file.add_account("Old Savings", "SAVINGS", closed_on=date(2015, 6, 30))
    first = file.add_account("First Checking", "CHECKING", closed_on=date(2015, 9, 30))
    jar = file.add_account("Coin Jar", "CASH", closed_on=date(2015, 12, 31))
    boat = file.add_account("Boat", "SYNTHETICTYPE")
    brokerage = file.add_account("Brokerage One", "BROKERAGENORMAL")
    plan = file.add_account("Old Plan", "DEFERREDCOMPRETIREMENT401K", closed_on=date(2016, 3, 31))
    fund, plan_fund = file.add_security("EXAMPLE INDEX FUND", "EXA"), file.add_security("EXAMPLE PLAN FUND")
    salary = file.add_category("Salary", kind.INCOME)
    food = file.add_category("Food", kind.EXPENSE)
    groceries = file.add_category("Groceries", kind.EXPENSE, parent=food)
    odd = file.add_category("???", kind.EXPENSE)
    file.add_cash(everyday, date(2015, 1, 2), "5000", opening=True)
    file.add_cash(first, date(2015, 1, 2), "300", opening=True)
    file.add_transfer(first, everyday, date(2015, 9, 1), "300")
    file.add_cash(old, date(2015, 1, 2), "120.5", opening=True)
    file.add_cash(jar, date(2015, 1, 2), "18.4", opening=True)
    for month in range(1, 13):
        file.add_cash(everyday, date(2015, month, 1), "2100", category=salary, payee="Synthetic Employer")
        file.add_cash(everyday, date(2015, month, 12), "-86.4", category=groceries, payee="Synthetic Grocer")
        file.add_transfer(everyday, holiday, date(2015, month, 20), "50")
    file.add_cash(everyday, date(2015, 8, 3), "-14.25", category=odd, payee="Synthetic Kiosk")
    file.add_cash(everyday, date(2015, 8, 9), "-30", payee="Synthetic Hardware")
    trains = file.add_category("Model Trains", kind.EXPENSE)
    file.add_cash(everyday, date(2015, 7, 7), "-45", category=trains, payee="Synthetic Toys")
    file.add_cash(boat, date(2015, 5, 1), "8000", opening=True)
    file.add_cash(everyday, date(2027, 1, 15), "-60", payee="Synthetic Insurance", reminder=True)
    for back in (400, 200, 60, 20, 3):
        file.add_cash(joint, record_day() - timedelta(days=back), "75.25", category=salary,
                      payee="Synthetic Employer")
    checks = [file.add_cash(everyday, day, "-25", payee="Synthetic Check") for day in
              (date(2015, 10, 5), date(2015, 11, 5), record_day() - timedelta(days=6))]
    file.db.executemany("UPDATE ZTRANSACTION SET ZRECONCILESTATUS = 0 WHERE Z_PK = ?", [(c,) for c in checks])
    file.add_transfer(everyday, brokerage, date(2015, 1, 5), "2000")
    file.add_action(brokerage, fund, date(2015, 1, 10), kind.BUY, units="10", amount="-1000")
    file.add_action(brokerage, fund, date(2015, 3, 20), kind.SELL, units="-3.25", amount="390")
    file.add_split(fund, date(2015, 6, 3), ("2", "1"))
    file.add_transfer(everyday, plan, date(2015, 1, 30), "1500")
    file.add_action(plan, plan_fund, date(2015, 1, 31), kind.BUY, units="100", amount="-1000")
    file.add_action(plan, plan_fund, date(2016, 3, 15), kind.SELL, units="-100", amount="1300")
    file.add_transfer(plan, everyday, date(2016, 3, 20), "1800")
    for index in range(16):
        day = date(2015 + index // 12, index % 12 + 1, 28)
        file.add_quote(fund, day, str(100 + index))
        file.add_quote(plan_fund, day, str(10 + index))
    return file.close().read_bytes()


def record_day() -> date:
    return date.fromisoformat(json.loads((record.FIXTURES / "clock.json").read_text())["ledger_today"])


# A row from the bank in Joint Checking, so that a file meets a feed there.
FEED = '''
import uuid
from datetime import date
from decimal import Decimal
from sqlalchemy import select
from purser import crypto, db, ledger
from purser.core import ledger as core
from purser.models import Connection, RawFetch
with db.get_sessionmaker()() as s:
    bank = s.scalars(select(Connection).where(Connection.provider == "simplefin")).first()
    raw = RawFetch(connection_id=bank.id, content_hash=uuid.uuid4().hex,
                   payload_enc=crypto.encrypt_json({"accounts": []}))
    s.add(raw); s.flush()
    ledger.create_flat_transaction(
        s, account_ref="assets.joint_checking", category_ref="expenses.dining", amount=Decimal("-12.00"), date=date(2026, 12, 23),
        payee_name="Synthetic Bakery", description="SYNTHETIC BAKERY", requested_status=core.Status.POSTED,
        origin=core.Origin.IMPORT, token=None, source_fetch_id=raw.id, content_hash=uuid.uuid4().hex)
    s.commit()
'''


def feed() -> None:
    ran = subprocess.run(["docker", "exec", "-i", serve.Server("review").purser, "python", "-"], input=FEED,
                         capture_output=True, text=True, check=False)
    if ran.returncode:
        raise SystemExit(ran.stderr[-3000:])


class Recorder:
    def __init__(self, device: check.Device):
        self.device, self.answers = device, []
        # The port for devices knows only the devices that signed in there. The server itself takes
        # a token that may no more than a member.
        status, _, data = device.request(
            "POST", "/tokens", json.dumps({"name": "Member", "scopes": ["read", "write"]}).encode(),
            {"Authorization": f"Bearer {device.access}", "Content-Type": "application/json"})
        assert status == 201, status
        self.member = json.loads(data)["token"]

    def send(self, person: str, path: str, body: bytes, type_: str) -> tuple[int, bytes]:
        if person == "admin":
            status, _, data = self.device.request("POST", path, body, {
                "Authorization": f"Bearer {self.device.access}", "Content-Type": type_})
            return status, data
        web = http.client.HTTPConnection(self.device.info["web"].removeprefix("http://"), timeout=60)
        web.request("POST", path, body, {"Authorization": f"Bearer {self.member}", "Content-Type": type_})
        answer = web.getresponse()
        return answer.status, answer.read()

    def ask(self, name: str, content: str | bytes, request: dict | None, *, commit: bool = False, order: str = "mdy",
            columns: dict | None = None, person: str = "admin", after: bool = False) -> dict:
        """As the app asks: the answer is kept with what makes the request another one."""
        kind = "quicken" if isinstance(content, bytes) else name.rsplit(".", 1)[1]
        if kind == "quicken":
            mark = uuid.uuid4().hex
            if request and not (HELD & {k for k, v in request["account_map"].items() if v}):
                # As the app: the server refuses this half when it names no account.
                request = {**request, "investments": None}
            sent = json.dumps(request or {"investments": {}}).encode()
            body = (f"--{mark}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"data\"\r\n"
                    "Content-Type: application/octet-stream\r\n\r\n").encode() + content + (
                   f"\r\n--{mark}\r\nContent-Disposition: form-data; name=\"request\"\r\n\r\n").encode() + sent + (
                   f"\r\n--{mark}--\r\n").encode()
            type_ = f"multipart/form-data; boundary={mark}"
        else:
            fields = {**(request or {}), "content": content, "date_format": order}
            body, type_ = json.dumps(fields | ({"column_map": columns} if columns else {})).encode(), "application/json"
        status, data = self.send(person, f"/import/{kind}" + ("" if commit else "/preview"), body, type_)
        answer = json.loads(data)
        print(f"{'import ' if commit else 'preview'} {person:6} {name:28} {status}",
              answer.get("detail", "") if status != 200 else answer["new_transactions"])
        self.answers.append({
            "file": name, "imports": commit, "person": person, "after": after, "order": order, "columns": columns,
            "request": request, "status": status, "answer": answer})
        return answer


def suggested(answer: dict) -> dict:
    """The request a preview suggests, as the app starts from it."""
    request = dict(answer["suggested_request"])
    for key, empty in (("account_map", {}), ("category_map", {}), ("account_options", {}),
                       ("balance_only_categories", [])):
        request[key] = request.get(key) or empty
    return request


def main() -> None:
    info = serve.Server("review").info() or serve.fail("not running: scripts/serve up --profile review")
    repo = os.environ.get("PURSER_SERVER_REPO") or serve.fail("set PURSER_SERVER_REPO")
    device = check.Device(info)
    device.sign_in()
    here = Recorder(device)
    files: dict[str, str | bytes] = {
        "Example Bank export.csv": BANK, "Card export.csv": CARD_EXPORT, "Household.qif": QIF,
        "Household.quicken": quicken(Path(repo)), "Member.quicken": members(Path(repo)), "Notes.quicken": another()}
    bank, card, qif, household, small, notes = files
    feed()
    here.ask(notes, files[notes], None)

    # A bank's export into an account there is, into a new one, and with the dates the other way.
    def into(request: dict, target: object) -> dict:
        return {**request, "account_map": {"__default__": target}}

    def look(name: str, targets: list, **how) -> dict:
        start = suggested(here.ask(name, files[name], None, **how))
        here.ask(name, files[name], start, **how)
        for target in targets:
            here.ask(name, files[name], into(start, target), **how)
        return into(start, targets[0])

    new = {"create": {"name": "Example Bank", "type": "checking"}}
    chosen = look(bank, [SAVINGS, new])
    look(bank, [SAVINGS], order="dmy")
    here.ask(card, CARD_EXPORT, None)
    columns = {"date": "When", "payee": "Where", "amount": "How Much"}
    on_card = look(card, [CARD], columns=columns)

    # A QIF file: a category that needs a place, and a card whose signs look reversed.
    start = suggested(here.ask(qif, QIF, None))
    here.ask(qif, QIF, start)
    placed = {**start, "category_map": {**start["category_map"], "???": None}}
    here.ask(qif, QIF, placed)

    # A Quicken file with something to decide in every step, and then for the months held twice and
    # for the day the bank feed starts.
    data = files[household]
    start = suggested(here.ask(household, data, None))
    feeds = next(a for a in here.ask(household, data, start)["accounts"] if a["name"] == "Joint Checking")
    steps = {**start, "category_map": {**start["category_map"], "???": None},
             "account_map": {**start["account_map"], "Old Savings": None,
                             "Boat": {"create": {"name": "Boat", "type": "property"}}},
             "investments": {**start["investments"], "security_map": {"EXAMPLE PLAN FUND": "EXPLAN"},
                             "skip_providers": ["EXPLAN"]}}
    overlaps = here.ask(household, data, steps)["overlaps"]

    def until(request: dict, day: str, *accounts: str) -> dict:
        options = request["account_options"]
        return {**request, "account_options": {
            **options, **{name: {**options.get(name, {}), "cutoff": day} for name in accounts}}}

    older = steps
    for overlap in overlaps:
        older = until(older, overlap["cutoff"], *overlap["file_accounts"])
        here.ask(household, data, older)
    for choice in feeds["cutoff_check"]["choices"]:
        here.ask(household, data, until(older, choice["cutoff"], "Joint Checking"))

    # One a member imports, whose holdings stay out.
    member = {"person": "member"}
    theirs = suggested(here.ask(small, files[small], None, **member))
    here.ask(small, files[small], theirs, **member)

    imported = [(bank, chosen, {}), (card, on_card, {"columns": columns}), (household, older, {}),
                (qif, placed, {}), (small, theirs, member)]
    for name, request, how in imported:
        here.ask(name, files[name], request, commit=True, **how)
        again = suggested(here.ask(name, files[name], None, after=True, **how))
        here.ask(name, files[name], again, after=True, **how)
        # What the app asks after an answer it did not get.
        if again != request:
            here.ask(name, files[name], request, after=True, **how)

    there = {account["path"]: account for account in device.get("/accounts?include_hidden=true&include_closed=true")}
    kept = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}
    created = [account for path, account in there.items() if path not in kept]
    text = json.dumps({"answers": here.answers, "created": created}, ensure_ascii=False, separators=(",", ":"))
    for path, number in kept.items():
        text = text.replace(there[path]["id"], number)
    numbers: dict[str, str] = {number: number for number in kept.values()}

    def renumber(match: re.Match[str]) -> str:
        return numbers.setdefault(match.group(0), f"00000000-0000-4000-8000-{len(numbers):012d}")

    text = re.sub(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", renumber, text)
    FOLDER.mkdir(exist_ok=True)
    (FOLDER / "answers.json").write_text(text + "\n")
    for name, content in files.items():
        (FOLDER / name.replace(".quicken", "-quicken.data")).write_bytes(content if isinstance(content, bytes) else content.encode())
    print(f"Import/answers.json  {len(here.answers)} answers, {len(text) // 1024} KB")


if __name__ == "__main__":
    main()
