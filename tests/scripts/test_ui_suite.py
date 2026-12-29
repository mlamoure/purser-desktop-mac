"""Tests of what the UI suite leaves behind: result folders, and rows on its server."""

import json
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
UI = Path(__file__).resolve().parents[1] / "ui"
sys.path[:0] = [str(UI / "vm"), str(UI / "server" / "stub")]

import run  # noqa: E402
import stub  # noqa: E402


class Results(unittest.TestCase):
    def test_each_captured_screen_and_system_has_its_own_folder(self):
        folders = {run.results(system, screen) for system in ("26", "27") for screen in (None, "bills", "accounts")}
        self.assertEqual(len(folders), 6)
        self.assertEqual(run.results("27", None), run.RESULTS / "macos-27")


class SchedulesCleanup(unittest.TestCase):
    """The Bills tests' cleanup, on a server that answers from here."""

    SCHEDULES = [
        {"id": "gym", "status": "active", "payee": "Suite Bills Gym", "memo": None},
        # What a test that failed halfway leaves: a payment to a card, which has no payee.
        {"id": "card", "status": "active", "payee": None, "memo": "Suite Bills Card 1234"},
        {"id": "done", "status": "ended", "payee": None, "memo": "Suite Bills Card 99"},
        {"id": "seeded", "status": "active", "payee": "City Power & Light", "memo": "Suite"},
    ]
    ROWS = {
        "card": {"instances": [{"transaction_id": "entered", "status": "pending"},
                               {"transaction_id": "planned", "status": "expected"}],
                 "matched_instances": [{"transaction_id": "bank", "status": "posted"}]},
        "done": {"instances": [{"transaction_id": "older", "status": "posted"}]},
    }

    def setUp(self):
        self.posts = []
        stub.CLEANED.clear()
        for name, stand_in in (("upstream", self.upstream), ("log", lambda *a, **k: None),
                               ("notify", lambda *a, **k: None)):
            patch = mock.patch.object(stub, name, stand_in)
            patch.start()
            self.addCleanup(patch.stop)

    def upstream(self, method, path, body=None, as_person=False):
        if method == "POST":
            self.posts.append(path)
            return 200, "application/json", b"{}"
        name = path.removeprefix("/schedules/")
        answer = self.SCHEDULES if "?" in path else self.ROWS.get(name, {})
        return 200, "application/json", json.dumps(answer).encode()

    def test_it_ends_transfers_and_voids_what_they_entered(self):
        status, answer = stub.suite_schedules_cleanup({"prefix": "Suite Bills "})
        self.assertEqual((status, answer), (200, {"ended": 2, "voided": 2, "failed": []}))
        self.assertEqual(self.posts, ["/schedules/gym/end", "/schedules/card/end",
                                      "/transactions/entered/void", "/transactions/older/void"])

    def test_what_is_cleaned_is_left_alone_the_next_time(self):
        stub.suite_schedules_cleanup({})
        self.posts.clear()
        stub.suite_schedules_cleanup({})
        self.assertEqual(self.posts, [])


class BudgetsCleanup(unittest.TestCase):
    def test_it_deletes_only_what_the_test_made_and_the_active_one_too(self):
        budgets = [{"id": "seeded", "name": "Demo budget", "is_active": False},
                   {"id": "mine", "name": "Suite Budget 27 Lines", "is_active": True}]
        sent = []

        def upstream(method, path, body=None, as_person=False):
            if method != "GET":
                sent.append((method, path))
            return 200, "application/json", json.dumps(budgets).encode()

        with mock.patch.object(stub, "upstream", upstream), \
                mock.patch.object(stub, "log", lambda *a, **k: None):
            status, answer = stub.suite_budgets_cleanup({"prefix": "Suite Budget 27 "})
        self.assertEqual((status, answer), (200, {"deleted": 1, "failed": []}))
        self.assertEqual(sent, [("PATCH", "/budgets/mine"), ("DELETE", "/budgets/mine")])


if __name__ == "__main__":
    unittest.main()
