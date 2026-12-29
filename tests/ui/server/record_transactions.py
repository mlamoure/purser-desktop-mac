#!/usr/bin/env python3
"""Records what Transactions and Go To… read beside the register from the running review server.

    scripts/serve up --profile review && python3 tests/ui/server/record_transactions.py

The AI's answers come from a stand-in provider that runs inside the server's container for as long
as this does: no request leaves the machine. The categories it changes are put back. Accounts have
the ids of Fixtures/accounts.json, so record after `record.py`.
"""

from __future__ import annotations

import contextlib
import json
import subprocess
import sys

sys.dont_write_bytecode = True
import record  # noqa: E402
import seed  # noqa: E402
import serve  # noqa: E402

FOLDER = record.FIXTURES / "Transactions"
PORT = 18431
# Gives one answer after another, then fails.
PROVIDER = """
import http.server, json, sys
answers = json.loads(sys.argv[1])
class Provider(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        body = {"choices": [{"message": {"content": answers.pop(0)}}]} if answers else {}
        self.send_response(200 if body else 429)
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())
    def log_message(self, *_): pass
server = http.server.HTTPServer(("127.0.0.1", int(sys.argv[2])), Provider)
for _ in range(len(answers) + 1):
    server.handle_request()
"""


@contextlib.contextmanager
def answering(running: serve.Server, server: seed.Client, answers: list[str]):
    """The server asks the stand-in, which gives these answers, for as long as this lasts."""
    provider = subprocess.Popen(["docker", "exec", running.purser, "timeout", "60", "python", "-c", PROVIDER,
                                 json.dumps(answers), str(PORT)])
    try:
        serve.wait_for("the stand-in provider", 20, lambda: serve.docker(
            "exec", running.purser, "python", "-c",
            f"import socket; s = socket.socket(); s.bind(('127.0.0.1', {PORT}))", check=False).returncode != 0)
        server.call("PUT", "/config", {"ai_provider": "local", "ai_model": "synthetic-model",
                                       "ai_base_url": f"http://127.0.0.1:{PORT}/v1"})
        yield
    finally:
        for name in ("ai_provider", "ai_model", "ai_base_url"):
            server.call("DELETE", f"/config/{name}")
        provider.terminate()


def main() -> None:
    running = serve.Server("review")
    info = running.info() or serve.fail("not running: scripts/serve up --profile review")
    server = seed.Client(info["web"])
    server.call("POST", "/auth/login", {"email": seed.ADMIN_EMAIL, "password": seed.ADMIN_PASSWORD})

    def get(path: str):
        return server.call("GET", path)

    accounts = {a["path"]: a["id"] for a in get("/accounts")}
    kept = {a["path"]: a["id"] for a in json.loads((record.FIXTURES / "accounts.json").read_text())}

    def write(name: str, answer: object) -> None:
        text = json.dumps(answer, ensure_ascii=False, separators=(",", ":"))
        for path, number in kept.items():
            text = text.replace(accounts[path], number)
        FOLDER.mkdir(exist_ok=True)
        (FOLDER / f"{name}.json").write_text(text + "\n")
        print(f"Transactions/{name}.json  {len(text) // 1024} KB")

    write("holdings", get("/holdings"))
    everyday = f"/transactions?account={accounts['assets.everyday_checking']}&limit=60"
    posted = [t for t in get(f"{everyday}&status=posted")["items"]
              if t["category_path"] and not t["is_transfer"] and t["amount"].startswith("-")][:7]
    waiting = get(f"{everyday}&status=expected")["items"][0]
    write("selection", get("/transactions/selection?" + "&".join(f"id={t['id']}" for t in posted[:2])))

    def set_category(ids: list[str], category: str, dry_run: bool) -> dict:
        return server.call("POST", "/transactions/categorize",
                           {"transaction_ids": ids, "category": category, "dry_run": dry_run})

    ids = [posted[0]["id"], waiting["id"]]
    preview = set_category(ids, "expenses.travel", True)
    applied = set_category(ids, "expenses.travel", False)
    changed = applied["results"][0]["id"]
    again = set_category([changed], "expenses.travel", True)
    set_category([changed], posted[0]["category_path"], False)
    write("categorize", {"preview": preview, "applied": applied, "again": again})

    # What giving a row another category and its own again leaves: the proof behind Undo. Only the
    # list says where a pending bank row's category came from: a person's comes back as it was, any
    # other has become the person's. A posted row is carried by a new row. The list never says it of
    # a row that a schedule wrote (origin `rule`), whose category becomes the person's as well.
    def read(row_id: str, status: str) -> dict:
        listed = next(t for t in get(f"/transactions?limit=200&status={status}")["items"] if t["id"] == row_id)
        return get(f"/transactions/{row_id}") | {"category_source": listed["category_source"]}

    def there_and_back(row: dict) -> dict | None:
        other = "expenses.travel" if row["category_path"] != "expenses.travel" else "expenses.dining"
        before = read(row["id"], row["status"])
        if set_category([row["id"]], other, False)["counts"]["changed"] != 1:
            return None
        server.call("POST", "/transactions/categorize", {
            "rows": [{"transaction_id": row["id"], "category": row["category_path"]}], "dry_run": False})
        return {"before": before, "after": read(row["id"], row["status"])}

    steps = []
    for status in ("pending", "posted"):
        for row in get(f"/transactions?limit=200&status={status}")["items"]:
            if row["is_transfer"] or row["split_lines"] or not row["category_path"]:
                continue
            if any(s["before"]["origin"] == row["origin"] and s["before"]["status"] == status for s in steps):
                continue
            if step := there_and_back(row):
                steps.append(step)
    bank = next(s["after"] for s in steps if (s["before"]["status"], s["before"]["origin"]) == ("pending", "import"))
    steps.append(there_and_back(bank))

    def say(category: str, confidence: float) -> str:
        return json.dumps({"category": category, "confidence": confidence})

    asked = posted[1:7]
    answers = [say("expenses.travel", 0.92), say(asked[1]["category_path"], 0.97), say("transfer", 0.88),
               say("expenses.travel", 0.41), "I cannot tell."]
    with answering(running, server, answers):
        write("status", get("/categorize/status"))
        result = server.call("POST", "/categorize/ask",
                             {"transaction_ids": [waiting["id"]] + [t["id"] for t in asked], "dry_run": False})
    write("ask", result)
    with answering(running, server, [say("expenses.dining", 0.95)]):
        server.call("POST", "/categorize/ask", {"transaction_ids": [bank["id"]], "dry_run": False})
    steps.append(there_and_back(read(bank["id"], "pending")))
    write("undo", steps)
    for row, was in zip(result["results"][1:], asked):
        if row["outcome"] == "changed":
            set_category([row["current_id"]], was["category_path"], False)


if __name__ == "__main__":
    main()
