#!/usr/bin/env python3
"""Tries, for each change on the account page, the one existing call that could take it back.

    scripts/serve down --profile review; scripts/serve up --profile review
    python3 tests/ui/server/prove_undo.py

A change may have an Undo only when that call leaves nothing different (DESIGN.md §10). This reads
the row, its place in the list and its history before the change and after the undo, and writes what
differs to `Fixtures/AccountEditing/undo.json`, which a test reads. It changes the server's rows: stop
that server afterwards.
"""

from __future__ import annotations

import json
import sys
import uuid
from collections.abc import Callable

sys.dont_write_bytecode = True
import record_editing  # noqa: E402

HARBOR = record_editing.HARBOR


def differences(a: object, b: object, path: str = "") -> set[str]:
    if isinstance(a, dict) and isinstance(b, dict):
        return {found for key in a.keys() | b.keys()
                for found in differences(a.get(key), b.get(key), f"{path}.{key}" if path else key)}
    if isinstance(a, list) and isinstance(b, list) and len(a) == len(b):
        return {found for x, y in zip(a, b) for found in differences(x, y, path)}
    return set() if a == b else {path}


class Proof:
    def __init__(self) -> None:
        self.home = record_editing.Household()
        self.home.recommend()
        self.kinds: list[dict] = []

    def find(self, text: str, status: str) -> str:
        return next(row["id"] for row in self.home.rows()
                    if text in (row["payee"] or row["description"] or "") and row["status"] == status)

    def state(self, number: str, path: str) -> tuple[dict, dict]:
        listed = next((row for row in self.home.rows(path) if row["id"] == number), None)
        _, own = self.home.ask("GET", f"/transactions/{number}?account={self.home.accounts[path]}")
        _, history = self.home.ask("GET", f"/transactions/{number}/history")
        return {"listed": listed, "row": own}, history

    @staticmethod
    def lines(history: dict) -> int:
        return sum(len(part) for part in history.values() if isinstance(part, list))

    def prove(self, kind: str, rows: list[str], change: tuple, undo: Callable[[object], tuple],
              path: str = HARBOR) -> None:
        before = [self.state(row, path) for row in rows]
        status, answer = self.home.ask(*change)
        if status >= 300:
            raise SystemExit(f"{kind}: {status} {answer}")
        back = undo(answer)
        refused, reply = self.home.ask(*back)
        after = [self.state(row, path) for row in rows]
        differ = sorted({found.split(".", 1)[1] if "." in found else found
                         for b, a in zip(before, after) for found in differences(b[0], a[0])})
        added = max(self.lines(a[1]) - self.lines(b[1]) for b, a in zip(before, after))
        rewritten = any(differences(b[1], a[1]) for b, a in zip(before, after))
        self.kinds.append({
            "kind": kind, "undo": " ".join(back[:2]).replace(rows[0], "{id}"),
            "refused": reply.get("detail") if refused >= 300 else None,
            "row": differ, "history_lines": added, "history": rewritten})
        print(f"{kind}: " + (f"refused: {reply}" if refused >= 300 else f"row {differ or 'same'}, history +{added}"))

    def run(self) -> None:
        def patch(kind: str, row: str, change: dict, back: dict) -> None:
            path = f"/transactions/{row}"
            self.prove(kind, [row], ("PATCH", path, change), lambda _: ("PATCH", path, back))

        manual = self.find("Wingtip Hardware", "pending")
        patch("memo, manual", manual, {"memo": "x"}, {"memo": "Paint and brushes"})
        patch("payee, manual", manual, {"payee": "x"}, {"payee": "Wingtip Hardware"})
        patch("amount, manual", manual, {"amount": "-1.00", "account": HARBOR}, {"amount": "-38.40", "account": HARBOR})
        patch("category, manual", manual, {"category": "expenses.shopping", "account": HARBOR},
              {"category": "expenses.home.improvement", "account": HARBOR})
        day = self.home.get(f"/transactions/{manual}")["date"]
        patch("date, manual", manual, {"date": self.home.ago(3)}, {"date": day})
        lines = {"dry_run": False, "lines": [
            {"category": "expenses.shopping", "amount": "-30.00"}, {"category": "expenses.home.improvement", "amount": "-8.40"}]}
        split = ("PUT", f"/transactions/{manual}/split", lines)
        unsplit = ("DELETE", f"/transactions/{manual}/split?category=expenses.home.improvement")
        self.prove("split, manual, category named", [manual], split, lambda _: unsplit)
        self.home.call(*split)
        self.prove("remove split, manual", [manual], unsplit, lambda _: split)
        self.home.call(*unsplit)
        self.prove("split, manual", [manual], split, lambda _: ("DELETE", f"/transactions/{manual}/split"))
        waiting = self.find("Tailspin Transit", "pending")
        patch("category, pending bank transaction", waiting, {"category": "expenses.shopping", "account": HARBOR},
              {"category": "expenses.travel", "account": HARBOR})

        coffee = self.find("Contoso Coffee", "posted")
        memo = f"/transactions/{coffee}/memo"
        self.prove("memo, posted", [coffee], ("PUT", memo, {"memo": "x"}), lambda _: ("PUT", memo, {"memo": None}))
        edit = {"account": HARBOR, "amount": "-7.45"}
        token = self.home.call("POST", f"/transactions/{coffee}/edit-preview", edit)["preview_token"]
        self.prove("amount, posted", [coffee], ("POST", f"/transactions/{coffee}/edit-apply", {
            **edit, "preview_token": token, "retry_key": str(uuid.uuid4()), "remove_matches": False}),
            lambda done: ("POST", f"/transactions/edits/{done['edit_id']}/undo"))
        fuel = self.find("Fabrikam Fuel", "posted")
        patch("category, posted", fuel, {"category": "expenses.shopping", "account": HARBOR},
              {"category": "expenses.auto.fuel", "account": HARBOR})
        grocer = self.find("Northwind Grocers", "posted")
        self.prove("void, posted", [grocer], ("POST", f"/transactions/{grocer}/void", {"dry_run": False}),
                   lambda _: ("POST", f"/transactions/{grocer}/restore"))
        void = ("POST", f"/transactions/{grocer}/void", {"dry_run": False})
        self.home.call(*void)
        self.prove("restore", [grocer], ("POST", f"/transactions/{grocer}/restore"), lambda _: void)
        payroll = next(row["id"] for row in self.home.rows() if row["split_lines"] == 3 and row["status"] == "posted")
        old = self.home.get(f"/transactions/{payroll}")["split"]["lines"]
        self.prove("remove split, posted", [payroll], ("DELETE", f"/transactions/{payroll}/split"),
                   lambda _: ("PUT", f"/transactions/{payroll}/split", {"dry_run": False, "lines": [
                       {"category": line["target"], "amount": line["amount"]} for line in old]}))
        vineyard = self.find("Coho Vineyard", "pending")
        self.prove("delete, manual", [vineyard], ("POST", f"/transactions/{vineyard}/void"),
                   lambda _: ("POST", f"/transactions/{vineyard}/restore"))

        for word, name in (("reject", "Book club"), ("confirm", "Workshop")):
            match = next(m for m in self.home.get("/matching/proposed") if m["schedule_name"] == name)
            card = next(c for c in self.home.get("/suggestions?kind=match&status=open&limit=25")
                        if match["posted_id"] in json.dumps(c))
            self.prove(f"{word} match", [match["posted_id"], match["expected_id"]],
                       ("POST", f"/matching/{match['id']}/{word}"), lambda _: ("POST", f"/suggestions/{card['id']}/undo"))
        club = next(m for m in self.home.get("/matching/proposed") if m["schedule_name"] == "Book club")
        self.prove("mark paid", [club["posted_id"], club["expected_id"]], ("POST", "/matching/match", {
            "expected_id": club["expected_id"], "posted_id": club["posted_id"]}),
            lambda done: ("POST", f"/matching/{done['id']}/unmatch"))
        pair = next(row["transfer_card"] for row in self.home.rows() if row["transfer_card"])
        both = [pair["outgoing_id"], pair["incoming_id"]]
        self.prove("not a transfer", both, ("POST", f"/suggestions/{pair['suggestion_id']}/decide",
                                            {"decision": "reject", "reject_scope": "exact"}),
                   lambda _: ("POST", f"/suggestions/{pair['suggestion_id']}/undo"))
        self.prove("link transfer", both, ("POST", "/matching/confirm-transfer", {
            "outgoing_id": both[0], "incoming_id": both[1], "create_rule": False}),
            lambda done: ("POST", f"/transactions/{done['merged_transaction_id']}/unlink-transfer"))
        link = ("POST", "/matching/confirm-transfer", {
            "outgoing_id": both[0], "incoming_id": both[1], "create_rule": False})
        merged = self.home.call(*link)["merged_transaction_id"]
        self.prove("unlink transfer", [merged], ("POST", f"/transactions/{merged}/unlink-transfer"), lambda _: link)

        lesson = self.find("Birch Music School", "expected")
        patch_back = ("POST", f"/transactions/{lesson}/reset-instance")
        self.prove("override", [lesson], ("PATCH", f"/transactions/{lesson}", {"amount": "-90.00", "account": HARBOR}),
                   lambda _: patch_back)
        later = [row["id"] for row in self.home.rows() if row["payee"] == "Birch Music School"
                 and row["status"] == "expected" and row["id"] != lesson][0]
        self.prove("skip", [later], ("POST", f"/expected/{later}/skip"),
                   lambda _: ("POST", f"/transactions/{later}/restore"))
        self.prove("enter", [lesson], ("POST", f"/expected/{lesson}/enter"), lambda _: patch_back)

        # No call takes a posting back; this is the one that puts a planned row back as it was.
        cash = next(a["path"] for a in self.home.get("/accounts") if a["type"] in ("cash", "checking", "savings") and not a["feed_provider"])
        bread = self.home.call("POST", "/transactions", {
            "account": cash, "category": "expenses.food.groceries", "amount": "-6.00", "date": self.home.ago(0),
            "payee": "Example Bakery", "status": "pending"})["id"]
        self.prove("post", [bread], ("POST", f"/transactions/{bread}/post"),
                   lambda _: ("POST", f"/transactions/{bread}/reset-instance"), cash)

        mark = f"/transactions/{self.find('Adventure Works', 'posted')}/cleared"
        harbor = self.home.accounts[HARBOR]
        self.prove("cleared mark", [mark.split("/")[2]], ("PUT", mark, {"cleared": True, "account": harbor}),
                   lambda _: ("PUT", mark, {"cleared": False, "account": harbor}))


def main() -> None:
    proof = Proof()
    proof.run()
    file = record_editing.FOLDER / "undo.json"
    file.write_text(json.dumps(proof.kinds, indent=1) + "\n")


if __name__ == "__main__":
    main()
