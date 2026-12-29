"""The review household's retirement accounts, for the investment pages: a plan whose holdings, lots
and closed lots come from a bank feed, and an account entered in Purser with a position in every
state (crypto, no price, a stale price, sold, a sale on its way). household.py runs this last.

A bank's holdings come only from a provider, so those are written inside the server's container,
with the server's own models. Everything else goes through the API. All of it is synthetic, and no
price is fetched.
"""

import json
import subprocess
from datetime import date as Day, timedelta
from decimal import Decimal

PLAN, ROTH = "assets.retirement_plan", "assets.roth_ira"
# A fund the bank names with a description, not a ticker.
TRUST = "EXAMPLE 2050 TRUST"

# Runs in the container. Reads {"path", "sets": [[day, [[symbol, shares, value, cost]]]]}.
FEED = """
import json, sys, uuid
from datetime import date, datetime, timezone
from decimal import Decimal
from purser import crypto, db, ledger
from purser.models import Connection, HoldingsSnapshot, RawFetch
plan = json.loads(sys.argv[1])
with db.get_sessionmaker().begin() as session:
    bank = Connection(provider="simplefin", status="active", last_fetch_at=datetime.now(timezone.utc),
                      backfill_complete=True)
    session.add(bank)
    session.flush()
    raw = RawFetch(connection_id=bank.id, content_hash=uuid.uuid4().hex, payload_enc=crypto.encrypt_json({
        "accounts": [{"id": "SYNTHETIC-PLAN", "name": "Retirement Plan", "currency": "USD", "balance": "0.00",
                      "balance-date": int(datetime.now(timezone.utc).timestamp())}]}))
    session.add(raw)
    session.flush()
    account = ledger.create_account(session, name="Retirement Plan", type_="brokerage", path=plan["path"],
                                    connection_id=bank.id, external_id="SYNTHETIC-PLAN", actor_token_id=None)
    for day, rows in plan["sets"]:
        for symbol, shares, value, cost in rows:
            session.add(HoldingsSnapshot(
                account_id=account.id, as_of=date.fromisoformat(day), symbol=symbol, quantity=Decimal(shares),
                market_value=Decimal(value), cost_basis=Decimal(cost), raw_fetch_id=raw.id))
"""


def cents(value: int) -> str:
    return str(Decimal(value) / 100)


def total_market(week: int) -> int:
    """The closes readme_screenshots.py gives EXTM, whose first week is 53 weeks ago."""
    dip = -1500 if 20 <= week <= 26 else 0
    return 21000 + week * 95 + ((week * 37) % 11 - 5) * 90 + dip


def feed_sets(today: Day) -> list:
    sets = []
    for week in range(53, -1, -1):
        at = 53 - week
        # 20 shares were sold 12 weeks ago.
        held = 80 if week > 12 else 60
        sets.append([(today - timedelta(days=7 * week)).isoformat(), [
            ["EXTM", str(held), cents(held * total_market(at)), str(held * 170)],
            ["EXBD", "210.5", cents(int(210.5 * 2 * (4980 - at * 6) / 2)), "10735.50"],
            [TRUST, "1200.125", cents(int(1200125 * (1810 + at * 7) / 1000)), "20500.00"],
        ]])
    return sets


def add(session, container: str, today: Day) -> None:
    def days(ago: int) -> str:
        return (today - timedelta(days=ago)).isoformat()

    def price(symbol: str, ago: int, close: str) -> None:
        session.json("POST", "/prices", {"symbol": symbol, "date": days(ago), "close": close})

    done = subprocess.run(["docker", "exec", "-i", container, "python", "-c", FEED,
                           json.dumps({"path": PLAN, "sets": feed_sets(today)})], capture_output=True, text=True)
    assert done.returncode == 0, done.stderr[-1500:]
    plan = next(a for a in session.json("GET", "/accounts") if a["path"] == PLAN)
    session.json("PATCH", f"/accounts/{plan['id']}", {"investment_kind": "401k"})
    lots(session, plan["id"], today)
    roth = session.json("POST", "/accounts", {
        "name": "Roth IRA", "type": "brokerage", "path": ROTH, "investment_kind": "roth_ira",
        "holdings_source": "manual"})
    session.json("POST", "/transactions/transfer", {
        "from_account": "assets.savings", "to_account": ROTH, "amount": "3000.00", "date": days(200)})

    def position(symbol: str, name: str, quantity: str, ago: int, **more: str) -> str:
        made = session.json("POST", f"/accounts/{roth['id']}/positions", {
            "symbol": symbol, "name": name, "quantity": quantity, "as_of": days(ago), **more})
        return made["id"]

    def event(position: str, **body: object) -> None:
        session.json("POST", f"/positions/{position}/events", body)

    price("EXCN", 0, "2.48137")
    price("EXCN", 90, "1.90215")
    price("EXOL", 45, "18.40")
    price("EXSD", 150, "31.00")
    fund = position("EXIN", "Example International Fund", "0", 190)
    event(fund, kind="buy", occurred_on=days(189), quantity="25", price="58.12", fees="4.95", funded_from="cash")
    event(fund, kind="buy", occurred_on=days(60), quantity="10.5", price="63.90", funded_from="cash")
    event(fund, kind="sell", occurred_on=days(1), quantity="5", price="65.90", settle_on=(today + timedelta(days=1)).isoformat())
    position("EXCN", "Example Coin", "412.25", 90, cost_basis="700.00", kind="crypto")
    position("EXOL", "Example Small Company", "30", 45, cost_basis="612.00")
    position("EXNP", "Example Private Fund", "15", 30)
    sold = position("EXSD", "Example Sold Fund", "20", 150, cost_basis="560.00")
    event(sold, kind="set_quantity", occurred_on=days(75), quantity="0")

    for symbol, mix in (
            ("EXTM", {"us_stocks": "100"}), ("EXIN", {"international_stocks": "100"}),
            ("EXBD", {"bonds": "100"}), (TRUST, {"us_stocks": "55", "international_stocks": "35", "bonds": "10"})):
        session.json("PUT", "/investments/allocation/mix", {"symbol": symbol, "mix": mix})


def lots(session, account: str, today: Day) -> None:
    """The broker's lot list: open lots, and closed ones with a wash sale and a transfer."""
    def days(ago: int) -> str:
        return (today - timedelta(days=ago)).isoformat()

    capture = {
        "as_of": today.isoformat(), "captured_at": f"{today.isoformat()}T00:05:00Z", "completeness": "partial",
        "positions": [{
            "symbol": "EXTM", "name": "Example Total Market Fund",
            "lots": [
                {"acquired_on": days(900), "quantity": "30", "basis_per_share": "151.20",
                 "acquisition": "plan_purchase", "plan": "Payroll", "external_ref": "L-2041"},
                {"acquired_on": days(420), "quantity": "20", "basis_per_share": "184.75",
                 "acquisition": "plan_purchase", "plan": "Payroll", "external_ref": "L-3107"},
                {"acquired_on": days(80), "quantity": "6.5", "basis_per_share": "248.10",
                 "acquisition": "drip", "external_ref": "L-4420"},
            ],
            "closed": [
                {"acquired_on": days(1300), "sold_on": days(84), "quantity": "14", "cost_basis": "1890.00",
                 "proceeds": "3421.60"},
                {"acquired_on": days(300), "sold_on": days(84), "quantity": "4", "cost_basis": "980.00",
                 "proceeds": "940.00", "wash_sale_adjustment": "40.00"},
                {"acquired_on": days(1250), "sold_on": days(170), "quantity": "2", "cost_basis": "275.00"},
            ],
        }],
    }
    preview = session.json("POST", f"/accounts/{account}/lot-captures", capture)
    assert not preview["conflicts"], preview["conflicts"]
    session.json("POST", f"/accounts/{account}/lot-captures",
                 {**capture, "dry_run": False, "expect_hash": preview["plan_hash"]})
