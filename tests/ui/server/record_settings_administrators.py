#!/usr/bin/env python3
"""Records what Settings, Users and Settings, Security read: people and the audit log. The server's
settings are in record_settings.py's answers.

    scripts/serve up --profile review && python3 tests/ui/server/record_settings_administrators.py

It adds four people and one token, and makes calls that end in every outcome the audit log has. Two
things have no call: a link to a sign-on provider, and a code that has expired. Those, an entry from
before outcomes were recorded and one whose delivery was never confirmed, are written to the
database. It runs once per server: take it down afterwards.

No one-time code, address or key of that server is kept: the synthetic backend makes up its own.
"""

from __future__ import annotations

import json
import subprocess
import sys
import urllib.error
import urllib.request

sys.dont_write_bytecode = True
import check  # noqa: E402
import kit  # noqa: E402
import serve  # noqa: E402
from record_accounts import ask, refused, send  # noqa: E402

FIXTURES = kit.FIXTURES / "SettingsAdministrators"
ADDRESS = "https://purser.example.com"
ISSUER = "https://auth.example.com/application/o/purser/"


def main() -> None:
    server = serve.Server("review")
    info = server.info() or serve.fail("not running: scripts/serve up --profile review")
    device = check.Device(info)
    device.sign_in()
    FIXTURES.mkdir(parents=True, exist_ok=True)

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n"
        text = text.replace(info["web"], ADDRESS).replace("suite-purser:8000", "purser.example.com")
        (FIXTURES / f"{name}.json").write_text(text)
        print(f"SettingsAdministrators/{name}.json  {len(text) // 1024} KB")

    def sql(statement: str) -> None:
        subprocess.run(
            ["docker", "exec", server.purser.replace("-purser", "-db"), "psql", "-U", "purser", "-d",
             "purser", "-v", "ON_ERROR_STOP=1", "-c", statement], check=True, capture_output=True)

    def person(email: str, role: str, sso_only: bool = False) -> dict:
        return send(device, "POST", "/users", {"email": email, "role": role, "sso_only": sso_only})

    def call(method: str, path: str, body: object = None, token: str | None = None) -> int:
        """At the web address: codes and API tokens are not taken where the apps connect."""
        request = urllib.request.Request(
            info["web"] + path, None if body is None else json.dumps(body).encode(),
            {"Content-Type": "application/json"} | ({"Authorization": f"Bearer {token}"} if token else {}),
            method=method)
        try:
            with urllib.request.urlopen(request, timeout=30) as answer:
                return answer.status
        except urllib.error.HTTPError as refusal:
            return refusal.code

    # People, in every state a row has.
    sam = person("sam@example.com", "member")
    if call("POST", "/auth/password/reset", {"email": "sam@example.com", "code": sam["reset_code"],
                                             "new_password": "synthetic-password-1"}) != 200:
        raise SystemExit("the one-time code was refused")
    jordan = person("jordan@example.com", "member", sso_only=True)
    sql(f"UPDATE users SET oidc_issuer = '{ISSUER}', oidc_subject = 'jordan' "
        f"WHERE id = '{jordan['id']}'")
    casey = person("casey@example.com", "admin")
    sql("UPDATE password_resets SET expires_at = now() - interval '1 day' "
        f"WHERE user_id = '{casey['id']}'")
    created = person("riley@example.com", "member")
    write("users", device.get("/users"))
    write("created", {**created, "reset_code": "", "reset_url": ""})
    issued = send(device, "POST", f"/users/{sam['id']}/password-reset", {})
    write("reset", {**issued, "reset_code": "", "reset_url": ""})
    write("email-taken", refused(device, "POST", "/users", {
        "email": "sam@example.com", "role": "member", "sso_only": False}))
    write("email-refused", refused(device, "POST", "/users", {
        "email": "nobody", "role": "member", "sso_only": False}))
    write("limit-refused", refused(device, "PUT", "/config", {"session_ttl_days": 0}))

    # Calls of an integration, one for each outcome and each use of privacy.
    token = send(device, "POST", "/tokens", {"name": "Household planner",
                                             "scopes": ["read"]})["token"]

    accounts = {account["path"]: account["id"] for account in device.get("/accounts")}
    calls = [
        ("GET", "/accounts?include_balances=true"),
        ("GET", f"/transactions?account={accounts['assets.checking']}&limit=12"),
        ("GET", f"/transactions?account={accounts['assets.checking']}&limit=12"
                "&withhold=payee,description,amount"),
        ("GET", "/transactions?q=nothing-has-this-name&limit=12"),
        ("GET", "/transactions/00000000-0000-4000-8000-000000000000"),
        ("GET", "/categories"),
    ]
    print("calls", [call(*what, token=token) for what in calls],
          call("POST", "/categories", {"name": "Refused", "path": "expenses.refused",
                                       "type": "category_expense"}, token))
    ask(device, "PUT", "/config", {"session_idle_hours": 48})
    ask(device, "PUT", "/config", {"session_idle_hours": 168})
    mine = "(SELECT id FROM audit_log WHERE action = '{}' AND channel = 'rest' ORDER BY at LIMIT 1)"
    sql(f"UPDATE audit_log SET outcome = NULL WHERE id = {mine.format('GET /accounts')}")
    sql(f"DELETE FROM audit_receipts WHERE event_id = {mine.format('GET /categories')}")

    found: dict[str, dict] = {}
    for view, most in (("sharing", 40), ("access", 40), ("changes", 60), ("technical", 40)):
        for entry in device.get(f"/audit/activity?view={view}&limit={most}")["items"]:
            found[entry["id"]] = entry
    entries = sorted(found.values(), key=lambda entry: (entry["at"], entry["id"]), reverse=True)
    write("activity", entries)
    write("options", device.get("/audit/options"))
    print(len(entries), "entries", {entry["outcome"] for entry in entries},
          [entry["privacy"] for entry in entries if entry["extra_fields"]][:1])


if __name__ == "__main__":
    main()
