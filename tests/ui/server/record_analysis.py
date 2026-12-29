#!/usr/bin/env python3
"""Records what the Performance and Allocation views read from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_analysis.py

The answers and the changes are kept as `record_investments.py` keeps them, in Fixtures/Analysis/,
with the same total returns and with closes for the funds the target mix is measured by. Take the
server down afterwards: the changes stay in it.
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
import record_investments as base  # noqa: E402
import serve  # noqa: E402
from record_bills import Device  # noqa: E402

# The funds of the target mix and of a second benchmark: symbol, last close, daily return.
FUNDS = (("VTI", 32810, 49), ("VXUS", 7420, 31), ("BND", 7385, 12), ("BIL", 9160, 9))
GROUPINGS = ("account", "holding", "tax_treatment", "asset_class")
TARGET = {"us_stocks": "55", "international_stocks": "25", "bonds": "15", "cash": "5"}


def funds(container: str, today: date) -> None:
    rows = []
    for symbol, last, daily in FUNDS:
        close = Decimal(last) / 100
        for ago in range(1, 1100):
            step = 1 + Decimal(daily + ((ago * 41) % 19 - 9) * 40) / 100_000
            rows.append([symbol, (today - timedelta(days=ago)).isoformat(), str(round(close, 4)),
                         None if ago == 1099 else str(round(step, 12))])
            close /= step
    done = subprocess.run(["docker", "exec", "-i", container, "python", "-c", base.CLOSES],
                          input=json.dumps(rows), capture_output=True, text=True)
    assert done.returncode == 0, done.stderr[-1500:]


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    device = Device(info)
    device.sign_in()
    today = date.fromisoformat(device.get("/clock")["ledger_today"])
    assert today.year == base.TODAY.year, "the day is moved within one year only"
    base.total_returns(device, server.purser, today)
    funds(server.purser, today)
    device.send("PUT", "/config", {"price_benchmarks": ["SPY", "VTI"]})
    everyone = device.get("/accounts?include_balances=true")
    ids = {a["path"]: a["id"] for a in everyone}
    ours = [ids[path] for path in (base.INDEX, base.STOCK, investments.PLAN, investments.ROTH)]
    earlier = (today - timedelta(days=90)).isoformat()
    start = (today - timedelta(days=60)).isoformat()
    before_all = "2020-01-01"
    groups = ("", "&group=brokerage", "&group=retirement")

    performance, allocation = "/investments/performance", "/investments/allocation"
    paths = []
    # The chart, without what record_investments.py has already.
    paths += [f"{performance}?chart=true&period={p}" for p in ("6m", "ytd")]
    paths += [f"{performance}?chart=true&start={start}", f"{performance}?chart=true&start={start}&end={today - timedelta(days=30)}"]
    paths += [f"{performance}?chart=true&account={a}&period={p}" for a in ours for p in ("3m",)]
    paths += [f"{performance}?chart=true&group={g}&period=3m" for g in ("retirement",)]
    # What a view compares with, on the shorter chart.
    chosen = ("&benchmark=none", "&benchmark=SPY", "&benchmark=VTI", "&benchmark=SPY&benchmark=VTI",
              "&benchmark=mix:target", "&benchmark=SPY&benchmark=mix:target")
    paths += [f"{performance}?chart=true&period=3m{b}" for b in chosen]
    paths += [f"{performance}?chart=true&group=brokerage&period=3m{b}" for b in chosen]
    for by in GROUPINGS:
        found = [f"{performance}?breakdown={by}"]
        paths += [f"{found[0]}{g}&period={p}" for g in groups for p in ("1m", "3m", "6m", "ytd", "1y", "all")]
        paths += [f"{found[0]}&start={start}", f"{found[0]}&start={start}&end={today - timedelta(days=30)}"]
        paths += [f"{found[0]}{g}&period=1y&end={earlier}" for g in groups[:2]]
        paths += [f"{found[0]}{g}&period=3m&benchmark={b}" for g in groups[:2] for b in ("none", "SPY", "VTI", "mix:target")]
    paths += [f"{performance}?breakdown={by}&account={a}&period={p}" for by in ("holding", "asset_class")
              for a in ours for p in ("3m", "1y")]
    # The mix, today, on an earlier day and before there was anything.
    scopes = [""] + ["group=brokerage", "group=retirement"] + [f"account={a}" for a in ours]
    paths += [f"{allocation}?{s}" if s else allocation for s in scopes]
    paths += [f"{allocation}?{s}as_of={d}" for s in ("", "group=brokerage&") for d in (earlier, before_all)]
    history = f"{allocation}/history"
    paths += [f"{history}?{s}&period={p}".replace("?&", "?") for s in scopes for p in ("3m",)]
    paths += [f"{history}?period=1y", f"{history}?group=brokerage&period=1y", f"{history}?period=1m"]
    paths += [f"{history}?start={start}", f"{history}?period=3m&end={earlier}", f"{history}?period=1y&end={before_all}",
              f"{history}?group=brokerage&period=1y&end={before_all}"]
    paths.append("/prices/status")

    def read(wanted: list[str]) -> dict[str, object]:
        """Each answer; a refusal is kept with its status."""
        found = {}
        for path in wanted:
            status, _, data = device.request("GET", path, headers={"Authorization": f"Bearer {device.access}"})
            assert status in (200, 422), f"GET {path}: {status} {data[:200]!r}"
            found[path] = json.loads(data) if status == 200 else {"refused": status, "body": json.loads(data)}
        return found

    answers = read(paths)
    # What a mix or a target can alter. The long charts are left out: they would be most of the file.
    again = [p for p in paths if p.startswith(allocation) and "period=1y" not in p and "/history?period=" not in p
             or p == f"{history}?period=3m" or "mix:target" in p and "group" not in p
             or "breakdown=asset_class" in p and "period=1y" in p]
    again += ["/holdings/portfolio?group_by=asset_class"]
    before, changes = read(again), []

    def change(path: str, body: dict) -> None:
        nonlocal before
        answer = device.send("PUT", path, body)
        after = read(again)
        changes.append({"method": "PUT", "path": path, "body": body, "answer": answer,
                        "then": {p: a for p, a in after.items() if before[p] != a}})
        before = after

    change(f"{allocation}/target", {"mix": TARGET})
    change(f"{allocation}/target", {"mix": None})
    change(f"{allocation}/mix", {"symbol": "EXOL", "mix": {"us_stocks": "100"}})
    change(f"{allocation}/mix", {"symbol": "EXOL", "mix": {"us_stocks": "60", "bonds": "40"}})
    change(f"{allocation}/mix", {"symbol": "EXOL", "mix": None})

    known = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}
    renamed = {a["id"]: known.get(a["path"], str(uuid.uuid5(uuid.NAMESPACE_URL, a["path"]))) for a in everyone}
    moved = base.TODAY - today

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        for old, new in renamed.items():
            text = text.replace(old, new)
        text = base.DAY.sub(lambda day: day[0] if day[0] == before_all
                            else (date.fromisoformat(day[0]) + moved).isoformat(), text)
        folder = record.FIXTURES / "Analysis"
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.json").write_text(text)
        print(f"Analysis/{name}.json  {len(text) // 1024} KB")

    def named(path: str) -> str:
        path, _, query = path.partition("?")
        return f"{path}?{'&'.join(sorted(query.split('&')))}" if query else path

    write("answers", {named(path): answer for path, answer in answers.items()})
    write("changes", [{**c, "then": {named(path): a for path, a in c["then"].items()}} for c in changes])


if __name__ == "__main__":
    main()
