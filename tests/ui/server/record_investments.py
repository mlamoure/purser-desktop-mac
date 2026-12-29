#!/usr/bin/env python3
"""Records what the investment pages read from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_investments.py

One file has the answer to each request by the request itself; the other has each change the tests
make, with the server's answer and the reads that differ after it. The days are moved so that the
server's day is the day in Fixtures/clock.json, and accounts have the ids of Fixtures/accounts.json,
so record after `record.py`.

It adds total returns to the server first, which come only from a price provider: the provider's
name leads nowhere inside the container, and the closes are made up here. Take the server down
afterwards: the changes stay in it.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
import uuid
from datetime import date, timedelta
from decimal import Decimal
from urllib.parse import quote

sys.dont_write_bytecode = True
import check  # noqa: E402
import investments  # noqa: E402
import record  # noqa: E402
import serve  # noqa: E402
from record_bills import Device  # noqa: E402

TODAY = date.fromisoformat(json.loads((record.FIXTURES / "clock.json").read_text())["ledger_today"])
INDEX, STOCK = "assets.brokerage", "assets.stock_plan"
DAY = re.compile(r"(?<!\d)20\d\d-\d\d-\d\d(?!\d)")

# Runs in the container. Reads [[symbol, day, close, factor]].
CLOSES = """
import json, sys
from datetime import date
from decimal import Decimal
from purser import db
from purser.models import SecurityPrice
with db.get_sessionmaker().begin() as session:
    for symbol, day, close, factor in json.load(sys.stdin):
        session.add(SecurityPrice(symbol=symbol, price_date=date.fromisoformat(day), source="tiingo",
                                  close=Decimal(close), total_return_factor=factor and Decimal(factor)))
"""


def total_returns(device: Device, container: str, today: date) -> None:
    """A provider's closes for the benchmark and for three holdings, each day of three years."""
    subprocess.run(["docker", "exec", "-u", "0", container, "sh", "-c",
                    "echo '127.0.0.1 api.tiingo.com' >> /etc/hosts"], check=True)
    rows = []
    for symbol, last, daily in (("SPY", 66200, 52), ("EXTM", 25855, 58), ("EXIN", 6606, 44), ("EXCO", 6486, 95)):
        close = Decimal(last) / 100
        for ago in range(1, 1100):
            # A daily return in hundred-thousandths, with a wobble that comes to nothing.
            step = 1 + Decimal(daily + ((ago * 37) % 23 - 11) * 45) / 100_000
            rows.append([symbol, (today - timedelta(days=ago)).isoformat(), str(round(close, 4)),
                         None if ago == 1099 else str(round(step, 12))])
            close /= step
    done = subprocess.run(["docker", "exec", "-i", container, "python", "-c", CLOSES],
                          input=json.dumps(rows), capture_output=True, text=True)
    assert done.returncode == 0, done.stderr[-1500:]
    device.send("PUT", "/config", {"price_provider": "tiingo", "price_api_key": "synthetic-key"})


def portfolios(accounts: dict[str, str], today: date) -> list[str]:
    found = []
    period = ("", "&period=1y")
    for scope in ("", "&group=brokerage", "&group=retirement"):
        for by in ("account", "holding", "tax_treatment", "asset_class"):
            found += [f"/holdings/portfolio?group_by={by}{scope}{p}" for p in period]
    found += [f"/holdings/portfolio?account={account}{p}" for account in accounts.values() for p in period]
    found += [f"/holdings/portfolio?group_by=account&period={p}" for p in ("3m", "all")]
    earlier = (today - timedelta(days=90)).isoformat()
    return found + [f"/holdings/portfolio?group_by=account{scope}&as_of={earlier}" for scope in ("", "&group=brokerage")]


def performances(today: date) -> list[str]:
    path, earlier = "/investments/performance?chart=true", (today - timedelta(days=90)).isoformat()
    return ([f"{path}&period={p}" for p in ("1m", "3m", "1y", "all")]
            + [f"{path}&group={g}&period=1y" for g in ("brokerage", "retirement")]
            + [f"{path}&group=brokerage&period=3m"]
            + [f"{path}{scope}&period=1y&end={earlier}" for scope in ("", "&group=brokerage")])


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    device = Device(info)
    device.sign_in()
    today = date.fromisoformat(device.get("/clock")["ledger_today"])
    assert today.year == TODAY.year, "the day is moved within one year only"
    total_returns(device, server.purser, today)
    everyone = device.get("/accounts?include_balances=true")
    ids = {a["path"]: a["id"] for a in everyone}
    ours = {path: ids[path] for path in (INDEX, STOCK, investments.PLAN, investments.ROTH)}
    plan, roth = ours[investments.PLAN], ours[investments.ROTH]

    def positions(account: str) -> dict[str, str]:
        return {p["symbol"]: p["id"] for p in device.get(f"/accounts/{account}/positions?include_closed=true")}

    def holding(account: str, symbol: str, position: str | None) -> list[str]:
        name = quote(symbol)
        found = [f"/accounts/{account}/positions?include_closed=true&symbol={name}",
                 f"/accounts/{account}/realized-gains?year={today.year}&symbol={name}",
                 f"/accounts/{account}/awards?symbol={name}&include_vests=true&include_zero=true"]
        performance = f"/investments/performance?account={account}&symbol={name}"
        found += [f"{performance}&period=1y&chart=true", f"{performance}&period=all"]
        if position:
            lots = f"/positions/{position}/lots"
            found += [f"{lots}?returns=true&show_closed={shown}" for shown in ("false", "true")]
            found += [f"{lots}?limit=200", f"{lots}?limit=200&returns=true&benchmark=none",
                      f"{lots}?limit=200&status=all"]
        return found

    def of_accounts() -> list[str]:
        found = []
        for account in ours.values():
            found += [f"/accounts/{account}/holdings/summary", f"/accounts/{account}/positions",
                      f"/accounts/{account}/positions?include_closed=true",
                      f"/accounts/{account}/captures?kind=lots&limit=200"]
        return found

    def details(position: str) -> list[str]:
        page = device.get(f"/positions/{position}/lots?limit=200&status=all")
        return [f"/lots/{lot['id']}" for lot in page["lots"]]

    base = portfolios(ours, today) + performances(today) + of_accounts() + ["/prices/status", "/prices/symbols"]
    shown = [(plan, "EXTM"), (plan, "EXBD"), (plan, investments.TRUST), (roth, "EXIN"), (roth, "EXSD"), (roth, "EXCN"),
             (ours[INDEX], "EXTM"), (ours[INDEX], "EXIN"), (ours[STOCK], "EXCO")]
    held = {account: positions(account) for account in ours.values()}
    for account, symbol in shown:
        base += holding(account, symbol, held[account].get(symbol))
    lots = details(held[plan]["EXTM"]) + details(held[ours[STOCK]]["EXCO"])
    base += lots

    def read(paths: list[str]) -> dict[str, object]:
        """Each answer; a refusal is kept with its status."""
        found = {}
        for path in paths:
            status, _, data = device.request("GET", path, headers={"Authorization": f"Bearer {device.access}"})
            assert status in (200, 422), f"GET {path}: {status} {data[:200]!r}"
            found[path] = json.loads(data) if status == 200 else {"refused": status, "body": json.loads(data)}
        return found

    answers = read(base)
    # What a change can alter, and is read again after it.
    again = [p for p in base if "/portfolio" in p and "period" not in p and "as_of" not in p
             or "/accounts/" in p or "/positions/" in p or p in lots]
    changes, before = [], {p: answers[p] for p in again}

    def change(method: str, path: str, body: dict, more=lambda answer: []) -> object:
        nonlocal before
        answer = device.send(method, path, body)
        after = read(again + more(answer))
        changes.append({"method": method, "path": path, "body": body, "answer": answer,
                        "then": {p: a for p, a in after.items() if before.get(p) != a}})
        return answer

    def undone(position: str) -> None:
        events = device.get(f"/positions/{position}/events")
        events = events.get("events", events) if isinstance(events, dict) else events
        newest = max((e for e in events if not e.get("reversed_by") and e["kind"] != "reversal"),
                     key=lambda e: e["created_at"])
        device.send("POST", f"/position-events/{newest['id']}/reverse", {})
        left = {p for p, a in read(again).items() if before[p] != a and "/positions" not in p}
        assert not left, f"the change was not undone in {left}"

    day, fund, small = today.isoformat(), held[roth]["EXIN"], held[roth]["EXOL"]
    change("POST", f"/positions/{fund}/events", {"kind": "buy", "occurred_on": day, "quantity": "2.5",
                                                 "price": "66.0125", "fees": "1.25", "funded_from": "none"})
    undone(fund)
    change("POST", f"/positions/{fund}/events", {"kind": "split", "occurred_on": day, "split_numerator": 2,
                                                 "split_denominator": 1})
    undone(fund)
    change("POST", f"/positions/{small}/events", {"kind": "set_quantity", "occurred_on": day, "quantity": "32"})
    undone(small)
    # From here on a change stays, and the next one comes after it.
    before = read(again)
    closed = answers[f"/positions/{held[plan]['EXTM']}/lots?returns=true&show_closed=true"]["closed"]
    washed = next(row for row in closed if row["wash_sale_adjustment"])
    change("POST", f"/lot-dispositions/{washed['id']}/void", {})
    before = read(again)
    change("PATCH", f"/lots/{lots[0].rsplit('/', 1)[1]}", {"plan": "Payroll plan"})
    before = read(again)
    grant = answers[f"/accounts/{ours[STOCK]}/awards?symbol=EXCO&include_vests=true&include_zero=true"]["awards"][0]
    change("PATCH", f"/awards/{grant['id']}", {"plan": "Welcome grant"})
    before = read(again)
    change("POST", f"/accounts/{roth}/positions", {"symbol": "EXBD", "quantity": "10", "as_of": day,
                                                   "cost_basis": "470.00"},
           lambda made: holding(roth, "EXBD", made["id"]))
    before = read(again)
    change("PATCH", f"/positions/{held[roth]['EXSD']}", {"closed": True})

    known = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}
    renamed = {a["id"]: known.get(a["path"], str(uuid.uuid5(uuid.NAMESPACE_URL, a["path"]))) for a in everyone}
    moved = TODAY - today

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        for old, new in renamed.items():
            text = text.replace(old, new)
        text = DAY.sub(lambda day: (date.fromisoformat(day[0]) + moved).isoformat(), text)
        folder = record.FIXTURES / "Investments"
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.json").write_text(text)
        print(f"Investments/{name}.json  {len(text) // 1024} KB")

    def named(path: str) -> str:
        path, _, query = path.partition("?")
        return f"{path}?{'&'.join(sorted(query.split('&')))}" if query else path

    write("answers", {named(path): answer for path, answer in answers.items()})
    write("changes", [{**c, "then": {named(path): a for path, a in c["then"].items()}} for c in changes])
    write("accounts", [a for a in everyone if a["path"] in (investments.PLAN, investments.ROTH)])


if __name__ == "__main__":
    main()
