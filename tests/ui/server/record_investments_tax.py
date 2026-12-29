#!/usr/bin/env python3
"""Records what the tax view, the sell estimate and the lot import read from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_investments_tax.py

The review household has sold nothing, and its only bank account with investments is a retirement
plan. So this first adds a taxable brokerage account whose holdings and lots come from a bank, with
sales, a wash sale, losses, shares in no lot, a lot without a cost and dividends. Then it records each
read by its request, each estimate and import by its body, and what the import changed. Days and
account IDs are moved as in `record_investments.py`. Take the server down afterwards: the additions
stay in it. With `--household` it only adds the account and writes the files to `build/lots/`, for captures beside the web.
"""

from __future__ import annotations

import json
import subprocess
import sys
import uuid
from datetime import date, timedelta
from decimal import Decimal

sys.dont_write_bytecode = True
import investments  # noqa: E402
import record  # noqa: E402
import serve  # noqa: E402
from record_bills import Device  # noqa: E402
from record_investments import DAY, INDEX, STOCK, TODAY  # noqa: E402

TAXED, NAME = "assets.taxable_brokerage", "Taxable Brokerage"
FEED = investments.FEED.replace("Retirement Plan", NAME).replace("SYNTHETIC-PLAN", "SYNTHETIC-TAXED")


def bank_account(device: Device, container: str, today: date) -> str:
    """The account, its holdings each week of two years, and the broker's lot list."""
    def days(ago: int) -> str:
        return (today - timedelta(days=ago)).isoformat()

    sets = []
    for week in range(110, -1, -1):
        total = investments.total_market(max(0, 53 - week))
        rows = [["EXTM", "60", 60 * total, "11200.00"], ["EXIN", "45", 45 * 6606, "2750.00"],
                ["EXBD", "50", 50 * 4980, "2551.00"],
                # The bank counts fewer than the lots of two weeks ago.
                ["EXOL", "12" if week >= 2 else "10", (12 if week >= 2 else 10) * 1840, "240.00"]]
        sets.append([(today - timedelta(days=7 * week)).isoformat(),
                     [[s, n, str(Decimal(v) / 100), c] for s, n, v, c in rows]])
    done = subprocess.run(["docker", "exec", "-i", container, "python", "-c", FEED,
                           json.dumps({"path": TAXED, "sets": sets})], capture_output=True, text=True)
    assert done.returncode == 0, done.stderr[-1500:]
    account = next(a["id"] for a in device.get("/accounts") if a["path"] == TAXED)
    device.send("PATCH", f"/accounts/{account}", {"investment_kind": "brokerage"})

    def capture(as_of: int, positions: list) -> None:
        body = {"as_of": days(as_of), "captured_at": f"{days(as_of)}T00:05:00Z", "completeness": "partial",
                "positions": positions}
        preview = device.send("POST", f"/accounts/{account}/lot-captures", body)
        assert not preview["conflicts"], preview
        device.send("POST", f"/accounts/{account}/lot-captures",
                    {**body, "dry_run": False, "expect_hash": preview["plan_hash"]})

    capture(14, [{"symbol": "EXOL", "name": "Example Small Company", "lots": [
        {"acquired_on": days(500), "quantity": "12", "basis_per_share": "20.00"}]}])
    # Yesterday's: lots of today cannot be sold before tomorrow.
    capture(1, [
        {"symbol": "EXTM", "name": "Example Total Market Fund", "lots": [
            {"acquired_on": days(900), "quantity": "20", "basis_per_share": "151.20"},
            {"acquired_on": days(300), "quantity": "10", "basis_per_share": "248.10"},
            {"acquired_on": days(20), "quantity": "10", "basis_per_share": "265.00"}],
         "closed": [
            {"acquired_on": days(1300), "sold_on": days(84), "quantity": "14", "cost_basis": "1890.00",
             "proceeds": "3421.60"},
            {"acquired_on": days(300), "sold_on": days(84), "quantity": "4", "cost_basis": "980.00",
             "proceeds": "940.00", "wash_sale_adjustment": "40.00"},
            {"acquired_on": days(1250), "sold_on": days(400), "quantity": "6", "cost_basis": "825.00",
             "proceeds": "1290.30"}]},
        {"symbol": "EXIN", "name": "Example International Fund", "lots": [
            {"acquired_on": days(700), "quantity": "25", "basis_per_share": "58.12"},
            {"acquired_on": days(100), "quantity": "15", "basis_per_share": "70.10"},
            {"acquired_on": days(60), "quantity": "5"}]},
    ])
    for category, amount, payee in (("income.dividends", "12.00", "Example Dividend"),
                                    ("income.interest", "0.50", "Example Interest"), ("income.uncategorized", "3.10", "Example Credit")):
        device.send("POST", "/transactions", {
            "account": TAXED, "amount": amount, "date": days(30), "payee": payee, "status": "posted",
            "category": category})
    return account


def broker_files(today: date) -> dict[str, str]:
    """What the tests and the captures import, by name."""
    def day(ago: int) -> str:
        return (today - timedelta(days=ago)).isoformat()

    return {
        "lots": "\n".join([
            "Symbol,Date Acquired,Quantity,Cost Basis,Date Sold,Proceeds",
            f"EXBD,{day(800)},30,1520.00,,", f"EXBD,{day(200)},20,1031.00,,",
            f"EXTM,{day(900)},20,3024.00,,", f"EXTM,{day(300)},10,2481.00,,", f"EXTM,{day(20)},10,2650.00,,",
            f"EXIN,{day(60)},5,331.25,,", f"EXTM,{day(1100)},3,495.00,{day(50)},771.30",
            f"EXOL,{day(500)},14,280.00,,", ""]),
        "sale": "\n".join([
            "Symbol,Date Acquired,Quantity,Cost Basis,Date Sold,Proceeds",
            f"EXTM,{day(1000)},2,330.00,{day(45)},515.20", ""]),
        "columns": "\n".join([
            "Name,Opened,Held,Paid", f"EXBD,{day(800)},30,1520.00", f"EXBD,{day(200)},20,1031.00", ""]),
        "mapped": "\n".join([
            "Name,Opened,Held,Paid,Closed,Received", f"EXTM,{day(1050)},1,170.00,{day(47)},258.40", ""]),
        "one-holding": "\n".join(["Date Acquired,Quantity,Cost Basis", f"{day(800)},30,1520.00", ""]),
        "dates": "\n".join(["Symbol,Date Acquired,Quantity,Cost Basis", "EXBD,03/04/2025,30,1520.00", ""]),
        "unreadable": "\n".join(["Symbol,Date Acquired,Quantity,Cost Basis", f"EXBD,{day(800)},30,1520.00",
                                 f"EXBD,{day(200)},many,1031.00", ""]),
    }


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    device = Device(info)
    device.sign_in()
    today = date.fromisoformat(device.get("/clock")["ledger_today"])
    assert today.year == TODAY.year, "the day is moved within one year only"
    last = today.year - 1

    def read(paths: list[str]) -> dict[str, object]:
        found = {}
        for path in paths:
            status, headers, data = device.request("GET", path, headers={"Authorization": f"Bearer {device.access}"})
            assert status == 200, f"GET {path}: {status} {data[:200]!r}"
            found[path] = json.loads(data) if "json" in headers["Content-Type"] else {"file": data.decode()}
        return found

    def taxes(scope: str) -> list[str]:
        found = [f"/investments/tax?{scope}".rstrip("?"), f"/investments/tax/sales.csv?{scope}{'&' * bool(scope)}year={today.year}"]
        for year in (today.year, last):
            found += [f"/investments/tax{part}?{scope}{'&' * bool(scope)}year={year}" for part in ("", "/sales")]
        return found + [f"/investments/tax/unsold?{scope}{'&' * bool(scope)}view={view}" for view in ("holding", "lot", "losses")]

    # The household of two accounts, which everybody's tests share, before anything is added.
    household = read(taxes("group=brokerage"))

    taxed = bank_account(device, server.purser, today)
    ids = {a["path"]: a["id"] for a in device.get("/accounts?include_balances=true")}

    def positions(account: str) -> dict[str, str]:
        return {p["symbol"]: p["id"] for p in device.get(f"/accounts/{account}/positions")}

    held = positions(taxed)
    index, stock = positions(ids[INDEX]), positions(ids[STOCK])
    # A sale from an account without lots, at the average cost.
    device.send("POST", f"/positions/{index['EXIN']}/events", {
        "kind": "sell", "occurred_on": (today - timedelta(days=40)).isoformat(), "quantity": "5", "price": "65.90"})
    if "--household" in sys.argv[1:]:
        folder = serve.ROOT / "build" / "lots"
        folder.mkdir(parents=True, exist_ok=True)
        for name, text in broker_files(today).items():
            (folder / f"{name}.csv").write_text(text)
        return

    scoped = ["", "group=brokerage", "group=retirement", f"account={taxed}", f"account={ids[INDEX]}", f"account={ids[STOCK]}"]
    ours = [ids[INDEX], ids[STOCK], taxed]
    base = [path for scope in scoped for path in taxes(scope)]
    base += [f"/positions/{p}/lots?limit=200" for p in [*held.values(), stock["EXCO"], index["EXIN"], index["EXTM"]]]
    base += [f"/accounts/{a}" for a in ours] + ["/accounts?include_balances=true"]
    for account in (taxed, ids[INDEX]):
        base += [f"/holdings/portfolio?account={account}", f"/accounts/{account}/holdings/summary",
                 f"/accounts/{account}/positions", f"/accounts/{account}/positions?include_closed=true",
                 f"/accounts/{account}/captures?kind=lots&limit=200"]
    base += [f"/holdings/portfolio?group_by=account{scope}" for scope in ("", "&group=brokerage", "&group=retirement")]
    answers, changes = read(base), []

    def post(path: str, body: dict, then: list[str] = []) -> dict:
        """Records what the server says to a body, refusals too, and the reads that differ after it."""
        status, _, data = device.request("POST", path, json.dumps(body).encode(), {
            "Authorization": f"Bearer {device.access}", "Content-Type": "application/json"})
        answer = json.loads(data)
        after = read(then)
        changes.append({"path": path, "body": body, "status": status, "answer": answer,
                        "then": {p: a for p, a in after.items() if answers.get(p) != a}})
        print(f"{path.rsplit('/', 1)[1]}  {status}  {json.dumps({**body, 'content': '…'} if 'content' in body else body)[:120]}")
        return answer

    # What a sale would do: every way to choose the lots, and what the sheet asks first.
    for symbol, holding, most, shares in (("EXTM", held["EXTM"], "60", "40"), ("EXIN", held["EXIN"], "45", "45"),
                                          ("EXCO", stock["EXCO"], "147", "147")):
        path = f"/positions/{holding}/sell-estimate"
        quantity = next(h["quantity"] for h in answers["/investments/tax/unsold?view=holding"]["holdings"]
                        if h["position_id"] == holding)
        assert Decimal(quantity) == Decimal(most)
        post(path, {"quantity": quantity, "method": "fifo"})
        for amount in {shares, "25", "50", "5"} if symbol == "EXTM" else {shares, "25"}:
            for method in ("fifo", "hifo", "lifo"):
                post(path, {"quantity": amount, "method": method})
    lots = {l["acquired_on"]: l["lot_id"] for l in answers["/investments/tax/unsold?view=lot"]["lots"]
            if l["position_id"] == held["EXTM"]}
    oldest, middle, newest = (lots[d] for d in sorted(lots))
    path = f"/positions/{held['EXTM']}/sell-estimate"
    post(path, {"quantity": "10", "lots": [{"lot_id": newest, "quantity": "10"}]})
    post(path, {"quantity": "15", "lots": [{"lot_id": middle, "quantity": "5"}, {"lot_id": newest, "quantity": "10"}]})
    post(path, {"quantity": "15", "lots": [{"lot_id": newest, "quantity": "10"}, {"lot_id": middle, "quantity": "5"}]})
    post(path, {"quantity": "12", "lots": [{"lot_id": newest, "quantity": "10"}, {"lot_id": "unallocated", "quantity": "2"}]})
    post(path, {"quantity": "99", "lots": [{"lot_id": newest, "quantity": "99"}]})

    files = broker_files(today)
    path = f"/accounts/{taxed}/lot-imports"

    def body(name: str, **more: object) -> dict:
        return {"content": files[name], "basis_policy": "keep", "dry_run": True, "skip_conflicts": False, **more}

    post(path, body("columns"))
    post(path, body("columns", column_map={"symbol": "Name", "acquired_on": "Opened", "quantity": "Held", "cost_basis": "Paid"}))
    post(path, body("one-holding"))
    post(path, body("one-holding", symbol="EXBD"))
    post(path, body("dates"))
    for order in ("mdy", "dmy"):
        post(path, body("dates", date_format=order))
    post(path, body("unreadable"))
    post(path, body("lots", completeness="partial"))
    preview = post(path, body("lots"))
    commit = {**body("lots"), "dry_run": False, "expect_hash": preview["plan_hash"]}
    post(path, {**commit, "expect_hash": "0" * 64})
    post(path, commit)
    post(path, {**commit, "skip_conflicts": True}, then=base)
    # What the server then says to the same file. It skipped some of it, so it plans it again.
    again = [device.send("POST", path, body("lots"))]
    # A file that goes in whole. After it the server knows it.
    preview = post(path, body("sale"))
    post(path, {**body("sale"), "dry_run": False, "expect_hash": preview["plan_hash"]})
    again.append(device.send("POST", path, body("sale")))
    assert [a["retry"] for a in again] == [False, True], again
    # A file whose columns are chosen by hand, and that goes in.
    post(path, body("mapped"))
    chosen = {"symbol": "Name", "acquired_on": "Opened", "quantity": "Held", "cost_basis": "Paid",
              "sold_on": "Closed", "proceeds": "Received"}
    preview = post(path, body("mapped", column_map=chosen))
    post(path, {**body("mapped", column_map=chosen), "dry_run": False, "expect_hash": preview["plan_hash"]})

    everyone = answers.pop("/accounts?include_balances=true")
    known = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}
    renamed = {a["id"]: known.get(a["path"], str(uuid.uuid5(uuid.NAMESPACE_URL, a["path"]))) for a in everyone}
    moved = TODAY - today

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        for old, new in renamed.items():
            text = text.replace(old, new)
        text = DAY.sub(lambda day: (date.fromisoformat(day[0]) + moved).isoformat(), text)
        folder = record.FIXTURES / "InvestmentsTax"
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.json").write_text(text)
        print(f"InvestmentsTax/{name}.json  {len(text) // 1024} KB")

    def named(path: str) -> str:
        path, _, query = path.partition("?")
        return f"{path}?{'&'.join(sorted(query.split('&')))}" if query else path

    write("household", {named(p.replace("group=brokerage&", "").replace("?group=brokerage", "")): a for p, a in household.items()})
    write("answers", {named(p): a for p, a in answers.items()})
    write("again", [{"path": path, "body": body(name), "answer": a} for name, a in zip(("lots", "sale"), again)])
    write("changes", [{**c, "then": {named(p): a for p, a in c["then"].items() if not p.startswith("/accounts?")}} for c in changes])
    write("account", next(a for a in everyone if a["path"] == TAXED))
    write("files", files)


if __name__ == "__main__":
    main()
