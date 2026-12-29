#!/usr/bin/env python3
"""Records what the Accounts page has beyond record.py: hidden and closed accounts, and syncs.

    scripts/serve up --profile review && python3 tests/ui/server/record_accounts.py

No bank is asked. The released server's own sync runs inside the review server's container, with a
bank made up here in place of the network, so the answers have the server's real shapes. It leaves
that server with more accounts and two connections whose requests are used up, so it runs once per
server: take it down afterwards. `record_accounts.py accounts` leaves the syncs out.
"""

from __future__ import annotations

import json
import subprocess
import sys

sys.dont_write_bytecode = True
import check  # noqa: E402
import kit  # noqa: E402
import serve  # noqa: E402

FIXTURES = kit.FIXTURES / "Accounts"
# The first is hidden and owes something; the second is closed.
ADDED = [
    ({"name": "Old Rewards Card", "type": "credit_card", "path": "liabilities.old_rewards_card"},
     "18.25"),
    ({"name": "Holiday Savings", "type": "savings", "path": "assets.holiday_savings"},
     None),
]

IN_CONTAINER = r'''
import json, sys, time
from datetime import UTC, datetime, timedelta
from sqlalchemy import select
from purser import crypto
from purser.api.feed import ConnectionSyncOut
from purser.db import get_sessionmaker
from purser.feed import service, simplefin
from purser.models import Account, Connection

day = lambda ago: int((datetime.now(UTC) - timedelta(days=ago)).timestamp())
bank = {}

def fetch(access_url, **_):
    answer = bank[access_url]
    if isinstance(answer, Exception):
        raise answer
    return json.loads(json.dumps(answer))

simplefin.fetch_accounts = fetch

def rows(account, *found):
    return {"errlist": [], "connections": [], "accounts": [{
        "id": account, "name": account, "currency": "USD", "balance": "425.10",
        "balance-date": day(0), "org": {"name": "Example Bank"}, "transactions": [
            {"id": f"{account}-{n}", "posted": day(1), "amount": amount, "description": payee}
            for n, (payee, amount) in enumerate(found)]}]}

out = {}
with get_sessionmaker()() as session:
    first = session.scalars(select(Connection).order_by(Connection.created_at)).first()
    second = Connection(provider="simplefin", backfill_complete=True)
    session.add(second)
    session.flush()
    for connection, url in ((first, "https://one.example.com"), (second, "https://two.example.com")):
        connection.credential_enc = crypto.encrypt(url)
    fed = session.scalars(select(Account).where(Account.path == "assets.joint_checking")).one()
    fed.external_id = "Joint"
    session.commit()
    ids = [first.id, second.id]

    def sync():
        found = service.sync_connections(session, ids, actor_token_id=None)
        return [ConnectionSyncOut(**(o.result or {}), connection_id=o.connection_id,
                                  provider=o.provider or "", ok=o.error is None, error=o.message
                                  ).model_dump(mode="json") for o in found]

    bank["https://one.example.com"] = rows("Joint", ("Fourth Coffee", "-6.40"), ("Contoso Market", "-51.25"),
                                           ("Example Pharmacy", "-17.75"))
    bank["https://two.example.com"] = rows("Unmapped")
    out["sync-rows"] = sync()
    out["sync-nothing"] = sync()
    bank["https://two.example.com"] = simplefin.SimpleFinError("accounts fetch failed with HTTP 503", status=503)
    out["sync-partly"] = sync()
    bank["https://two.example.com"] = rows("Unmapped")
    for _ in range(30):
        if all(service.next_fetch_at(session, i) for i in ids):
            break
        service.sync_connections(session, ids, actor_token_id=None)
print(json.dumps(out))
'''


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    device = check.Device(info)
    device.sign_in()
    known = {account["path"] for account in device.get("/accounts?include_hidden=true&include_closed=true")}
    today = device.get("/clock")["ledger_today"]
    for account, owed in ADDED:
        if account["path"] in known:
            continue
        made = send(device, "POST", "/accounts", account)
        if owed is None:
            send(device, "POST", f"/accounts/{made['id']}/close", {})
            continue
        send(device, "POST", "/transactions", {
            "account": made["id"], "category": "expenses", "amount": f"-{owed}", "date": today,
            "payee": "Contoso Coffee", "status": "posted"})
        send(device, "PATCH", f"/accounts/{made['id']}", {"hidden": True})
    FIXTURES.mkdir(parents=True, exist_ok=True)

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        (FIXTURES / f"{name}.json").write_text(text)
        print(f"Accounts/{name}.json  {len(text)} bytes")

    paths = {account["path"] for account, _ in ADDED}
    every = device.get("/accounts?include_balances=true&include_hidden=true&include_closed=true")
    write("hidden-and-closed", [account for account in every if account["path"] in paths])
    # What the New Account sheet gets: both forms, a price, and a path that is taken.
    asset = {"name": "Example Car", "type": "property", "path": "assets.example_car", "currency": "USD",
             "asset_kind": "car"}
    write("created-account", send(device, "POST", "/accounts", {"name": "Example Cash", "type": "cash",
                                                                "currency": "USD"}))
    made = send(device, "POST", "/accounts", asset)
    write("created-asset", made)
    write("created-price", send(device, "POST", f"/accounts/{made['id']}/value-changes", {
        "as_of": today, "amount": "18000.00", "kind": "capital", "note": "Purchase price"}))
    write("path-taken", refused(device, "POST", "/accounts", asset))
    if sys.argv[1:] == ["accounts"]:
        return
    ran = subprocess.run(["docker", "exec", "-i", server.purser, "python", "-"], input=IN_CONTAINER,
                         capture_output=True, text=True, check=False)
    if ran.returncode:
        raise SystemExit(ran.stderr[-3000:])
    for name, answer in json.loads(ran.stdout.splitlines()[-1]).items():
        write(name, answer)
    write("connections-used", device.get("/connections"))


def ask(device: check.Device, method: str, path: str, body: object) -> tuple[int, dict]:
    status, _, raw = device.request(method, path, json.dumps(body).encode(), {
        "Authorization": f"Bearer {device.access}", "Content-Type": "application/json"})
    return status, json.loads(raw)


def send(device: check.Device, method: str, path: str, body: object) -> dict:
    status, answer = ask(device, method, path, body)
    if status >= 300:
        raise SystemExit(f"{method} {path}: {status} {answer}")
    return answer


def refused(device: check.Device, method: str, path: str, body: object) -> dict:
    status, answer = ask(device, method, path, body)
    if status < 400:
        raise SystemExit(f"{method} {path} was not refused: {status}")
    return {"status": status, "answer": answer}


if __name__ == "__main__":
    main()
