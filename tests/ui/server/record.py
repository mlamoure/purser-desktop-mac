#!/usr/bin/env python3
"""Records the synthetic backend's fixtures from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record.py [overview]

The answers are the released server's own, on synthetic data, so the app's synthetic mode has the
real shapes. Run it when the supported release changes an answer. The day of the recording becomes
"today" in synthetic mode. With `overview` it records only that page's own answers.
"""

from __future__ import annotations

import json
import sys
from datetime import date, timedelta

sys.dont_write_bytecode = True
import check  # noqa: E402
import kit  # noqa: E402
import serve  # noqa: E402

FIXTURES = kit.FIXTURES
READS = {
    "accounts": "/accounts?include_balances=true",
    "categories": "/categories",
    "clock": "/clock",
    "person": "/auth/me",
    "connections": "/connections",
    "connections-inventory": "/connections/inventory",
    "attention-summary": "/attention/summary",
    "net-worth": "/charts/net-worth",
    # One chart for each kind of account that has a chart of its own shape.
    "balance": "/accounts/{assets.checking}/charts/balance?history=3m&forecast=30",
    "balance-card": "/accounts/{liabilities.card}/charts/balance?history=3m&forecast=30",
    "balance-brokerage": "/accounts/{assets.brokerage}/charts/balance?history=3m",
    "transactions": "/transactions?account={assets.everyday_checking}&limit=12"
                    "&status=pending&status=posted&status=expected",
}

# The Overview's, for the household in clock.json: its rows are those around that day.
OVERVIEW = {
    "potential": "/networth/potential",
    "budgets": "/budgets",
    "config": "/config",
    "tokens": "/tokens",
    "coming": "/transactions?status=expected&start={today}&end={later}"
              "&sort=date&direction=asc&limit=8",
    "recent": "/transactions?status=pending&status=posted&limit=8",
}


def record_overview(device: check.Device, write) -> None:
    today = json.loads((FIXTURES / "clock.json").read_text())["ledger_today"]
    later = (date.fromisoformat(today) + timedelta(days=30)).isoformat()
    (FIXTURES / "Overview").mkdir(exist_ok=True)
    for name, path in OVERVIEW.items():
        write(f"Overview/{name}", device.get(path.format(today=today, later=later)))
    budget = device.get("/budgets")[0]["id"]
    write("Overview/budget-status", device.get(f"/budgets/{budget}/status"))
    # The days ahead alone, for each checking account by name: with any history the lowest day
    # may be a past one.
    write("Overview/forecasts", {
        account["name"]: device.get(f"/accounts/{account['id']}/charts/balance?history=off&forecast=30")
        for account in device.get("/accounts") if account["type"] == "checking"})


def main() -> None:
    info = serve.Server("review").info() or serve.fail("not running: scripts/serve up --profile review")
    device = check.Device(info)
    device.sign_in()
    accounts = {account["path"]: account["id"] for account in device.get("/accounts")}

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        (FIXTURES / f"{name}.json").write_text(text)
        print(f"{name}.json  {len(text) // 1024} KB")

    if sys.argv[1:] == ["overview"]:
        return record_overview(device, write)
    for name, path in READS.items():
        for account, number in accounts.items():
            path = path.replace("{" + account + "}", number)
        write(name, device.get(path))
    today = device.get("/clock")["ledger_today"]
    write("spending", device.get(f"/charts/spending?start={today[:8]}01&end={today}"))
    write("budget", device.get(f"/budgets/{device.get('/budgets')[0]['id']}/charts/actual"))
    record_overview(device, write)


if __name__ == "__main__":
    main()
