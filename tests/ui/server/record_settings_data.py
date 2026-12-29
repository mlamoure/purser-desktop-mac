#!/usr/bin/env python3
"""Records what the Settings panes for connections, categories, rules and market data show.

    scripts/serve up --profile review && python3 tests/ui/server/record_settings_data.py

No bank and no price provider is asked. The released server's own sync, price test and price fetch
run inside the review server's container with a bank and a provider made up here in place of the
network, so the answers have the server's real shapes. It leaves that server with more connections,
rules and settings, so it runs once per server: take it down afterwards.
"""

from __future__ import annotations

import json
import subprocess
import sys
from datetime import date, timedelta

sys.dont_write_bytecode = True
import check  # noqa: E402
import kit  # noqa: E402
import serve  # noqa: E402
from record_accounts import refused, send  # noqa: E402

FIXTURES = kit.FIXTURES / "Settings"

IN_CONTAINER = r'''
import json, sys
from datetime import UTC, date, datetime, timedelta
import httpx
from sqlalchemy import select
from purser import crypto
from purser.api import feed as feed_api, positions as price_api
from purser.db import get_sessionmaker
from purser.feed import service, simplefin
from purser.holdings import prices
from purser.models import Account, Connection

step = STEP
now = datetime.now(UTC)
day = lambda ago: int((now - timedelta(days=ago)).timestamp())
ONE, TWO = "https://one.example.com", "https://two.example.com"

def account(id, name, login, balance, ago=0, rows=()):
    return {"id": id, "name": name, "conn_id": login, "currency": "USD", "balance": balance,
            "balance-date": day(ago), "transactions": [
                {"id": f"{id}-{n}", "posted": day(back), "amount": amount, "description": text}
                for n, (text, amount, back) in enumerate(rows)]}

def moves(sign, text):
    return [(text, f"{sign}{amount}", back) for amount, back in
            (("45.00", 34), ("45.00", 20), ("45.00", 6), ("60.00", 27), ("60.00", 13))]

bank = {
    ONE: {"errlist": [{"code": "con.auth", "msg": "Example Credit Union asks you to sign in again.",
                       "conn_id": "CON-2"},
                      {"code": "gen.", "msg": "Example Bank answered slowly; some rows may follow later."}],
          "connections": [{"conn_id": "CON-1", "name": "Example Bank", "org_id": "example-bank"},
                          {"conn_id": "CON-2", "name": "Example Credit Union", "org_id": "example-cu"}],
          "accounts": [
              account("Joint", "Joint Checking", "CON-1", "437.10", rows=moves("-", "EXAMPLE OUT 11")),
              account("Visa", "Example Rewards Visa", "CON-1", "-212.40",
                      rows=[("Contoso Market", "-51.25", 2), ("Fourth Coffee", "-6.40", 1)]),
              account("Club", "Holiday Club", "CON-1", "25.00"),
              account("Share", "Share Savings", "CON-2", "1250.00", ago=9)]},
    TWO: {"errlist": [], "connections": [{"conn_id": "CON-3", "name": "Riverside Bank", "org_id": "riverside"}],
          "accounts": [account("Reserve", "Reserve Checking", "CON-3", "980.00",
                               rows=moves("", "EXAMPLE IN 22"))]},
}
simplefin.fetch_accounts = lambda access_url, **_: json.loads(json.dumps(bank[access_url]))
out = {}
with get_sessionmaker()() as session:
    first = session.scalars(select(Connection).order_by(Connection.created_at)).first()
    if step == "connect":
        second = Connection(provider="simplefin", backfill_complete=True)
        session.add(second)
        session.flush()
        first.backfill_complete = False
        for connection, url in ((first, ONE), (second, TWO)):
            connection.credential_enc = crypto.encrypt(url)
        fed = session.scalars(select(Account).where(Account.path == "assets.joint_checking")).one()
        fed.external_id = "Joint"
        session.commit()
        ids = [first.id, second.id]
        service.sync_connections(session, ids, actor_token_id=None)
        out["ids"] = [str(i) for i in ids]
    if step == "fetch":
        today = now.date()
        out["refetched"] = feed_api.RefetchOut(**service.refetch_connection(
            session, connection_id=first.id, start=today - timedelta(days=30), end=today, accounts=None,
            actor_token_id=None)).model_dump(mode="json")
        out["older"] = feed_api.BackfillOut(**service.backfill_connection(
            session, connection_id=first.id, windows=8, actor_token_id=None)).model_dump(mode="json")
if step == "prices":
    def answer(request):
        # Printed headers hide the key, so it is asked for by name.
        if "bad-key" in str(request.url) + request.headers.get("authorization", ""):
            return httpx.Response(401, json={"detail": "Invalid token."})
        rows, back = [], 12
        while back >= 1:
            at = now.date() - timedelta(days=back)
            rows.append({"date": f"{at}T00:00:00.000Z", "close": 104.25, "adjClose": 104.25})
            back -= 1
        return httpx.Response(200, json=rows)
    client = httpx.Client(transport=httpx.MockTransport(answer))
    test = lambda r: price_api.PriceTestOut(ok=r.ok, provider=r.provider, status=r.status,
                                            reason=r.reason).model_dump(mode="json")
    out["price-key-refused"] = test(prices.probe_provider("tiingo", "bad-key", client=client))
    out["price-key-accepted"] = test(prices.probe_provider("tiingo", "good-key", client=client))
    got = prices.run_fetch(client=client)
    out["prices-fetched"] = price_api.FetchOut(
        provider=got.provider, skipped=got.skipped, fallback=got.fallback,
        fallback_skipped=got.fallback_skipped, crypto_provider=got.crypto_provider,
        crypto_skipped=got.crypto_skipped, symbols=got.symbols, fetched=got.fetched,
        failed=[price_api.FetchFailedOut(**f) for f in got.failed],
        accounts_projected=got.accounts_projected, accounts_failed=got.accounts_failed,
        stale=[price_api.StaleOut(**s) for s in got.stale], not_covered=got.not_covered,
    ).model_dump(mode="json")
print(json.dumps(out))
'''


def inside(server: serve.Server, step: str) -> dict:
    ran = subprocess.run(["docker", "exec", "-i", server.purser, "python", "-"],
                         input=IN_CONTAINER.replace("STEP", repr(step), 1), capture_output=True, text=True,
                         check=False)
    if ran.returncode:
        raise SystemExit(ran.stderr[-3000:])
    return json.loads(ran.stdout.splitlines()[-1])


def write(name: str, answer: object) -> None:
    FIXTURES.mkdir(parents=True, exist_ok=True)
    text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
    (FIXTURES / f"{name}.json").write_text(text)
    print(f"Settings/{name}.json  {len(text)} bytes")


def connections(server: serve.Server, device: check.Device, ids: dict[str, str]) -> None:
    one, two = inside(server, "connect")["ids"]
    today = date.fromisoformat(device.get("/clock")["ledger_today"])
    for connection, external, account in ((one, "Share", ids["assets.savings"]),
                                          (two, "Reserve", ids["assets.everyday_checking"])):
        send(device, "POST", f"/connections/{connection}/map",
             {"external_id": external, "account_id": account, "starting_balance": False,
              "feed_start": (today - timedelta(days=45)).isoformat()})
    send(device, "POST", f"/connections/{one}/ignore", {"external_id": "Club", "ignored": True})
    write("connections", device.get("/connections"))
    write("inventory", device.get("/connections/inventory"))
    write("discovered", [device.get(f"/connections/{c}/discovered") for c in (one, two)])
    # What the Map sheet lists, with the day each account would import from.
    write("map-accounts", device.get("/accounts?include_hidden=true&include_closed=true"
                                     "&include_proposed_feed_start=true"))
    write("mapped", send(device, "POST", f"/connections/{one}/map", {
        "external_id": "Visa", "starting_balance": True,
        "create": {"name": "Example Rewards Visa", "type": "credit_card",
                   "path": "liabilities.example_rewards_visa", "currency": "USD"}}))
    for name, answer in inside(server, "fetch").items():
        write(name, answer)
    write("setup-token-refused", refused(device, "POST", "/connections", {"setup_token": "not a token"}))


def rules(device: check.Device, ids: dict[str, str]) -> None:
    categories = {c["path"]: c["id"] for c in device.get("/categories")}
    checking = ids["assets.checking"]
    joint = ids["assets.joint_checking"]
    everyday = ids["assets.everyday_checking"]

    def make(**body: object) -> str:
        return send(device, "POST", "/rules", body)["id"]

    make(type="categorize", priority=10, activate=True, account_ids=[checking], match_field="payee",
         match_mode="contains", match_text="Contoso Market", direction="debit",
         category_id=categories["expenses.food.groceries"])
    make(type="categorize", priority=20, match_field="description", match_mode="prefix",
         match_text="FOURTH COFFEE", amount_max="25.00", category_id=categories["expenses.dining.coffee"])
    paused = make(type="categorize", priority=30, activate=True, match_field="payee_or_description",
                  match_mode="equals", match_text="Example Pharmacy",
                  category_id=categories["expenses.medical.pharmacy"])
    send(device, "POST", f"/rules/{paused}/state", {"state": "disabled"})
    gone = make(type="categorize", priority=40, activate=True, match_field="payee", match_mode="contains",
                match_text="Example Hobby", category_id=categories["expenses.entertainment.hobbies"])
    send(device, "POST", f"/rules/{gone}/state", {"state": "archived"})
    make(type="rename", activate=True, match_field="description", match_mode="prefix", match_text="EXMPL COF",
         payee_name="Example Coffee")
    start = (date.fromisoformat(device.get("/clock")["ledger_today"]) - timedelta(days=60)).isoformat()
    linked = make(type="transfer_link", pair_account_a=joint, pair_account_b=everyday, amount_exact="45.00",
                  effective_from=start, window_days=3)
    path = f"/rules/{linked}/state"
    first = refused(device, "POST", path, {"state": "active"})
    write("rule-would-link", first)
    count = int(first["answer"]["detail"].split("confirm_links=")[1].split()[0].strip(".;,)"))
    send(device, "POST", path, {"state": "active", "confirm_links": count})
    make(type="transfer_link", pair_account_a=joint, pair_account_b=everyday, amount_exact="60.00",
                 effective_from=start, window_days=3)
    write("rule-change-would-link", refused(device, "PATCH", f"/rules/{linked}", {"amount_exact": None}))
    write("rules", device.get("/rules"))
    write("rule-links", device.get(f"/rules/{linked}/links"))


def categories(device: check.Device) -> None:
    parent = next(c for c in device.get("/categories") if c["path"] == "expenses.food")
    write("category-added", send(device, "POST", "/categories", {
        "name": "Snacks", "description": None, "type": parent["type"], "parent_id": parent["id"],
        "currency": "USD"}))
    used = next(c for c in device.get("/categories") if c["path"] == "expenses.food.groceries")
    write("category-in-use", refused(device, "DELETE", f"/categories/{used['id']}", None))


def market(server: serve.Server, device: check.Device) -> None:
    write("config", send(device, "PUT", "/config", {
        "price_provider": "tiingo", "price_api_key": "good-key", "sync_schedule": {
            "preset": "daily", "hour": 6, "minute": 30}}))
    send(device, "PUT", "/prices/symbols/VOD", {"skip_providers": False, "aliases": {"eodhd": "VOD.LSE"}})
    send(device, "PUT", "/prices/symbols/BTC", {"skip_providers": False, "aliases": {}, "kind": "crypto"})
    send(device, "PUT", "/prices/symbols/EXPLAN", {"skip_providers": True, "aliases": {}})
    write("price-symbols", device.get("/prices/symbols"))
    write("price-closes-dropped", send(device, "DELETE", "/prices/symbols/EXPLAN/provider-closes", None))
    for name, answer in inside(server, "prices").items():
        write(name, answer)
    write("price-status", device.get("/prices/status"))
    check_body = {"provider": "local", "base_url": "http://127.0.0.1:9/v1", "use_stored_key": False}
    write("ai-models", send(device, "POST", "/config/ai/models", check_body))
    write("ai-test", send(device, "POST", "/config/ai/test", {**check_body, "model": "example-model"}))


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    device = check.Device(info)
    device.sign_in()
    ids = {a["path"]: a["id"] for a in device.get("/accounts")}
    connections(server, device, ids)
    categories(device)
    rules(device, ids)
    market(server, device)


if __name__ == "__main__":
    main()
