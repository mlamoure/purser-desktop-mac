#!/usr/bin/env python3
"""Records what Settings' General, Agents & API and Devices read, for an administrator and a member.

    scripts/serve up --profile review && python3 tests/ui/server/record_settings.py

The released server's own code makes the rows inside the review server's container, and the server
answers the reads over HTTP to a Mac's sign-in of each person, so the answers have the real shapes.
No agent runs and no receiver exists: a delivery's outcome is written where the server writes it.
The value of a token or a secret is never recorded. It leaves that server with more people, tokens
and webhooks, so it runs once per server: take it down afterwards.
"""

from __future__ import annotations

import json
import subprocess
import sys

sys.dont_write_bytecode = True
import kit  # noqa: E402
import serve  # noqa: E402

FIXTURES = kit.FIXTURES / "Settings"

IN_CONTAINER = r'''
import base64, hashlib, json, urllib.error, urllib.request, uuid
from datetime import UTC, datetime, timedelta
from sqlalchemy import select
from purser import crypto, webhooks
from purser.admin import grants, service
from purser.db import get_sessionmaker
from purser.models import (ApiToken, Event, EventCallbackRequest, EventSubscription, User,
                           WebhookDelivery)

now = datetime.now(UTC)
ago = lambda **t: now - timedelta(**t)
VERIFIER = "v" * 64
CHALLENGE = base64.urlsafe_b64encode(hashlib.sha256(VERIFIER.encode()).digest()).rstrip(b"=").decode()
BACK = "http://127.0.0.1:49152/callback"

def device(session, user, client, name, by, days=0):
    code = grants.issue_code(session, user=user, client=grants.CLIENTS[client], device_name=name,
                             redirect_uri=BACK, code_challenge=CHALLENGE, actor_token_id=by,
                             role_access=True)
    issued = grants.exchange_code(session, code=code, client_id=client, redirect_uri=BACK,
                                  code_verifier=VERIFIER)
    token = session.get(ApiToken, issued.access_token_id)
    grant = session.get(grants.OAuthGrant, token.grant_id)
    grant.created_at = ago(days=days, hours=2)
    if days:
        grant.last_used_at = ago(days=days // 2, hours=3)
    return issued.access_token

with get_sessionmaker()() as session:
    admin = session.scalars(select(User).where(User.role == "admin")).first()
    first = session.scalars(select(ApiToken).where(ApiToken.kind == "session")).first().id
    # The sign-ins the test tools made.
    grants.end_for_user(session, admin.id)
    member = service.create_user(session, email="kim@example.com", password="suite-only-password-0002",
                                 display_name="Kim Example", actor_token_id=first)
    signed_in = {
        "admin": device(session, admin, "purser-mac", "Studio Mac", first),
        "member": device(session, member, "purser-mac", "Kim's MacBook", first),
    }
    device(session, admin, "purser-linux", "Workshop Laptop", first, days=12)
    device(session, admin, "purser-web", "Firefox on Linux", first, days=3) if grants.CLIENTS["purser-web"].redirect_paths else None
    device(session, member, "purser-linux", "Kitchen Desktop", first, days=30)

    def token(name, scopes, days, used=None, expires=None, user=admin):
        row, _ = service.create_token(session, user=user, name=name, scopes=scopes,
                                      expires_at=expires, actor_token_id=first)
        row.created_at, row.last_used_at = ago(days=days), used
        session.flush()
        return row

    agent = token("ledger-helper", ["read", "write"], 90, ago(minutes=5))
    watcher = token("bill-watcher", ["read"], 45, ago(hours=9), now + timedelta(days=45))
    token("budget-script", ["read"], 200)
    token("old-import", ["read", "write"], 400, ago(days=60), ago(days=35))
    token("kim-notes", ["read"], 20, ago(days=2), user=member)

    for origin, row, status, asks, days in [
        ("https://agent-gateway.example.com", agent, "pending", 3, 1),
        ("https://old-gateway.example.com:8443", watcher, "dismissed", 1, 6),
    ]:
        session.add(EventCallbackRequest(token_id=row.id, origin=origin, status=status, asks=asks,
                                         first_asked_at=ago(days=days), last_asked_at=ago(hours=2)))

    def subscription(row, event, arguments, **more):
        url = "https://receiver.example.com/purser"
        session.add(EventSubscription(
            handle=uuid.uuid4().hex, token_id=row.id, token_hash=row.token_hash, event_name=event,
            arguments=arguments, url=url, origin="https://receiver.example.com",
            callback_key=uuid.uuid4().hex, secret_enc=crypto.encrypt("synthetic"), cursor_at=now,
            cursor_id=uuid.uuid4(), expires_at=now + timedelta(days=2), **more))

    subscription(agent, "bill.late", {}, last_delivery_at=ago(hours=5))
    subscription(watcher, "budget.threshold", {"category": "expenses.dining"},
                 last_error="timeout", failed_since=ago(hours=3))

    hook = webhooks.create_subscription(
        session, url="https://receiver.example.com/hook", event_types=["*"], secret="synthetic-secret",
        actor_token_id=first, kind="generic", filters=None, include_corrections=False, auth_header=None,
        openclaw=None)
    failing = webhooks.create_subscription(
        session, url="https://reports.example.com/purser", event_types=["transaction.posted"], secret=None,
        actor_token_id=first, kind="generic",
        filters={"account": "assets", "min_amount": "100.00", "direction": "in", "text": ["refund", "payroll"]},
        include_corrections=True, auth_header={"name": "Authorization", "value": "Bearer synthetic"}, openclaw=None)
    webhooks.create_subscription(
        session, url="https://openclaw.example.com", event_types=["bill.late", "budget.threshold"], secret=None,
        actor_token_id=first, kind="openclaw", filters=None, include_corrections=False, auth_header=None,
        openclaw={"token": "synthetic-hook-token", "agent_id": "my-agent",
                  "instruction": "Tell me the amount and date."})
    webhooks.deactivate_subscription(session, subscription_id=hook.id, actor_token_id=first)
    webhooks.update_subscription(session, subscription_id=hook.id, changes={"active": True}, actor_token_id=first)
    events = session.scalars(select(Event).order_by(Event.at.desc()).limit(4)).all()
    for n, (row, status, answer, tries) in enumerate([
        (hook, "delivered", 204, 1), (hook, "delivered", 200, 2), (hook, "pending", None, 0),
        (failing, "failed", 500, 5)]):
        session.add(WebhookDelivery(
            subscription_id=row.id, event_id=events[n].id, status=status, attempts=tries, response_status=answer,
            created_at=ago(hours=n + 1), next_attempt_at=now + timedelta(hours=1),
            last_attempt_at=ago(hours=n + 1) if tries else None))
    session.commit()
    ids = {"hook": str(hook.id), "failing": str(failing.id)}

def ask(who, path, method="GET", body=None):
    request = urllib.request.Request("http://127.0.0.1:8000" + path, method=method,
                                     data=None if body is None else json.dumps(body).encode(),
                                     headers={"Authorization": "Bearer " + signed_in[who],
                                              "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=30) as answer:
            return json.loads(answer.read())
    except urllib.error.HTTPError as error:
        return {"status": error.code, "answer": json.loads(error.read())}

out = {
    "tokens": ask("admin", "/tokens?include_expired=true"),
    "devices": ask("admin", "/oauth/grants"),
    "connect": ask("admin", "/connect"),
    "network": ask("admin", "/config/network"),
    "receiver-requests": ask("admin", "/events/callback-requests?include_dismissed=true"),
    "event-subscriptions": ask("admin", "/events/subscriptions"),
    "webhooks": ask("admin", "/webhooks"),
    "event-types": ask("admin", "/webhooks/event-types"),
    "deliveries": ask("admin", f"/webhooks/{ids['hook']}/deliveries"),
    "member-person": ask("member", "/auth/me"),
    "member-tokens": ask("member", "/tokens?include_expired=true"),
    "member-devices": ask("member", "/oauth/grants"),
    "member-connect": ask("member", "/connect"),
}
refusals = {
    "time-zone": ask("admin", "/config", "PUT", {"timezone": "Mars/Olympus"}),
    "grafana": ask("admin", "/config", "PUT", {"grafana_url": "grafana"}),
    "origin": ask("admin", "/config", "PUT", {"event_callback_origins": ["http://a.example.com"]}),
    "password": ask("admin", "/auth/password", "POST",
                    {"current_password": "not-the-password", "new_password": "another-password"}),
    "webhook-http": ask("admin", "/webhooks", "POST", {
        "url": "http://receiver.example.com/hook", "secret": "synthetic-secret",
        "auth_header": {"name": "Authorization", "value": "Bearer synthetic"}}),
    "webhook-filter": ask("admin", "/webhooks", "POST", {
        "url": "https://receiver.example.com/hook", "filters": {"min_amount": "much"}}),
    "member-config": ask("member", "/config"),
}
out["refusals"] = refusals
created = ask("admin", "/tokens", "POST", {"name": "recorded", "scopes": ["read"]})
out["created-token"] = {**created, "token": None}
out["webhook-test"] = ask("admin", f"/webhooks/{ids['hook']}/test", "POST")
print(json.dumps(out))
'''


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    ran = subprocess.run(["docker", "exec", "-i", server.purser, "python", "-"], input=IN_CONTAINER,
                         capture_output=True, text=True, check=False)
    if ran.returncode:
        raise SystemExit(ran.stderr[-3000:])
    FIXTURES.mkdir(parents=True, exist_ok=True)
    for name, answer in json.loads(ran.stdout.splitlines()[-1]).items():
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        # Where this one runs is the machine's own matter.
        text = text.replace(info["web"].removeprefix("http://"), "purser.example.com")
        text = text.replace("127.0.0.1:8443", "purser.example.com:8443")
        (FIXTURES / f"{name}.json").write_text(text)
        print(f"Settings/{name}.json  {len(text)} bytes")


if __name__ == "__main__":
    main()
