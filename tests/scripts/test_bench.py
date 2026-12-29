"""Tests how scripts/bench reads a machine's log and judges it, on a log made up here."""

import contextlib
import io
import json
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts" / "lib"))

import bench  # noqa: E402


def entry(at: float, kind: str, name: str, words: str = "", number: int = 1, subsystem: str = bench.APP) -> str:
    second, part = divmod(round(at * 1_000_000), 1_000_000)
    return json.dumps({
        "timestamp": f"2026-01-02 03:04:{second:02}.{part:06}-0500", "processID": 7, "signpostID": number,
        "subsystem": subsystem, "signpostType": kind, "signpostName": name, "eventMessage": words})


def step(at: float, name: str) -> str:
    return entry(at, "event", "Step", name, subsystem=bench.DRIVER)


def judged(*lines: str) -> dict:
    return bench.judge(*bench.read("\n".join([*lines, '{"count":3,"finished":1}'])))


class Reading(unittest.TestCase):
    def test_a_mark_belongs_to_the_step_it_began_in(self):
        found = judged(
            step(1, "arrow"), entry(1.1, "begin", "Key"), entry(1.13, "end", "Key", "after 30 ms"), step(2, "-"),
            entry(2.1, "begin", "Key"), entry(2.9, "end", "Key"))
        self.assertEqual([round(time) for time in found["arrow"]["app"]], [30])

    def test_marks_that_overlap_are_told_apart(self):
        found = judged(
            step(1, "arrow"), entry(1.1, "begin", "Key", number=1), entry(1.2, "begin", "Key", number=2),
            entry(1.21, "end", "Key", "after 10 ms", number=2),
            entry(1.3, "end", "Key", "after 200 ms", number=1))
        self.assertEqual([round(time) for time in found["arrow"]["app"]], [200, 10])

    def test_the_time_since_the_key_counts_not_only_the_interval(self):
        found = judged(
            step(1, "arrow"), entry(1.1, "begin", "Key"), entry(1.11, "end", "Key", "after 140.5 ms"))
        self.assertEqual(found["arrow"]["app"], [140.5])

    def test_a_mark_that_lost_the_time_of_its_click_is_no_figure(self):
        found = judged(
            step(1, "open account"), entry(1.1, "begin", "Page"), entry(1.11, "end", "Page", "after 75.5 ms"),
            entry(3.1, "begin", "Page"), entry(3.1007, "end", "Page"))
        self.assertEqual(found["open account"]["app"], [])

    def test_a_scroll_is_its_longest_stall(self):
        found = judged(
            step(1, "wheel"), entry(1.1, "begin", "Scroll"),
            entry(4, "end", "Scroll", "longest 12.25 ms, turns 90"))
        self.assertEqual(found["wheel"]["app"], [12.25])


class Judging(unittest.TestCase):
    def test_making_an_answer_into_rows_is_the_apps_time_and_not_the_servers(self):
        found = judged(
            step(1, "sort"), entry(1.1, "begin", "Waiting"), entry(1.4, "begin", "Read"),
            entry(1.45, "end", "Read"), entry(1.46, "end", "Waiting"), entry(1.46, "begin", "Rows"),
            entry(1.48, "end", "Rows"))
        self.assertEqual(round(found["sort"]["app"][0]), 70)
        self.assertEqual(round(found["sort"]["server"][0]), 310)

    def test_the_total_of_a_selection_is_found_in_the_step_that_selects(self):
        found = judged(
            step(1, "select all"), entry(1.1, "begin", "Selection"), entry(1.12, "end", "Selection", "after 20 ms"),
            entry(1.4, "begin", "Total"), entry(1.41, "end", "Total"), step(2, "-"))
        self.assertEqual([round(time) for time in found["select all"]["app"]], [20])
        self.assertEqual([round(time) for time in found["total"]["app"]], [10])

    def test_memory_counts_only_when_every_page_was_read_before(self):
        def passes(*counts: int) -> bool:
            lines = []
            for number, count in enumerate(counts):
                at = 20 * number
                lines.append(step(at, "whole"))
                for page in range(count):
                    lines += [entry(at + 1 + page / 20, "begin", "Rows"), entry(at + 1.04 + page / 20, "end", "Rows")]
                lines.append(step(at + 19, "-"))
            return bench.was_read(*bench.read("\n".join(lines)))
        self.assertTrue(passes(bench.PAGES - 1, 1, 0))
        self.assertFalse(passes(bench.PAGES - 1, 0, 0))
        self.assertTrue(passes(bench.PAGES, bench.LATE))
        self.assertFalse(passes(bench.PAGES, bench.LATE + 1))
        self.assertFalse(passes())

    def test_every_row_was_read_or_the_steps_that_need_it_say_nothing(self):
        def found(count: int) -> dict:
            lines = [step(0, "whole")]
            for page in range(count):
                lines += [entry(1 + page / 20, "begin", "Rows"), entry(1.04 + page / 20, "end", "Rows")]
            lines += [step(20, "-"), step(21, "select every"), entry(22, "begin", "Selection"),
                      entry(22.01, "end", "Selection", "after 12 ms"), step(23, "-")]
            return bench.judge(*bench.read("\n".join(lines)))
        self.assertEqual(len(found(bench.PAGES)["select every"]["app"]), 1)
        self.assertEqual(found(bench.PAGES // 3)["select every"]["app"], [])

    def report(self, **times: list[float]) -> tuple[bool, str]:
        every = {name: {"app": times.get(name, [1.0]), "server": []} for name, *_ in bench.STEPS}
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            met = bench.report(every)
        return met, said.getvalue()

    def test_one_line_for_each_interaction_and_every_budget_met(self):
        met, said = self.report()
        self.assertTrue(met)
        self.assertEqual(len(said.splitlines()), 1 + len(bench.STEPS))

    def test_one_slow_time_misses_the_budget(self):
        met, said = self.report(wheel=[4.0, 4.0, 51.0])
        self.assertFalse(met)
        self.assertEqual(said.count("MISSED"), 1)

    def test_a_step_that_left_no_mark_is_not_a_pass(self):
        met, said = self.report(live=[])
        self.assertFalse(met)
        self.assertIn("NOT MEASURED", said)

    def test_what_xctest_measured_is_read_in_milliseconds_and_megabytes(self):
        found = [
            {"identifier": "com.apple.dt.XCTMetric_ApplicationLaunch-AppLaunch.duration", "displayName": "",
             "unitOfMeasurement": "s", "measurements": [0.5, 0.75]},
            {"identifier": "com.apple.dt.XCTMetric_Memory-org.example.App.physical", "displayName": "",
             "unitOfMeasurement": "kB", "measurements": [2500.0]},
            {"identifier": "com.apple.dt.XCTMetric_Memory-org.example.App.physical_peak", "displayName": "",
             "unitOfMeasurement": "kB", "measurements": [900000.0]}]
        self.assertEqual(bench.launches(found), [500, 750])
        self.assertEqual(bench.growth(found), [2.5])


class Machine:
    """Stands for a test machine: it writes down what it is told, and one of its test runs can fail."""

    name = "made-up"

    def __init__(self, failing: str = ""):
        self.failing, self.told = failing, []

    def run(self, script: str, check: bool = True, stdout=None):
        self.told.append(script)
        failed = bool(self.failing) and f"{self.failing}.xcresult" in script
        return types.SimpleNamespace(returncode=65 if failed else 0, stdout=b"")

    def push(self, *_): pass

    def forward(self, *_): pass

    def pull(self, path: str, _): self.told.append(f"pull {path}")


class Measuring(unittest.TestCase):
    def measured(self, machine: Machine) -> bool:
        info = {"https_port": 1, "public_https_port": 2}
        with tempfile.TemporaryDirectory() as folder, mock.patch.multiple(
                bench, RESULTS=Path(folder), as_people_run_it=mock.Mock(), surroundings=mock.Mock(return_value="")), \
                mock.patch.object(bench.guest, "throwaway", lambda *_: contextlib.nullcontext(machine)), \
                mock.patch.object(bench.run, "test_run", return_value=(Path("made-up.xctestrun"), [])), \
                mock.patch.object(bench.run, "suite", return_value=""), \
                contextlib.redirect_stdout(io.StringIO()):
            return bench.measure("27", info)[0]

    def test_launch_is_over_before_the_marks_are_written_down_and_the_rest_comes_after(self):
        machine = Machine()
        self.assertTrue(self.measured(machine))
        order = [next(place for place, said in enumerate(machine.told) if words in said)
                 for words in ("launch.xcresult", "log stream", "ledger.xcresult", "pull /Users/admin/marks.ndjson")]
        self.assertEqual(order, sorted(order))
        launch, ledger = (machine.told[place] for place in (order[0], order[2]))
        self.assertIn("-only-testing:PurserUITests/LedgerPerformanceTests/testLaunch", launch)
        self.assertIn("-skip-testing:PurserUITests/LedgerPerformanceTests/testLaunch", ledger)
        self.assertTrue({"pull /Users/admin/suite/launch.xcresult", "pull /Users/admin/suite/ledger.xcresult"}
                        <= set(machine.told))

    def test_either_run_that_fails_fails_the_bench(self):
        self.assertFalse(self.measured(Machine("launch")))
        self.assertFalse(self.measured(Machine("ledger")))


if __name__ == "__main__":
    unittest.main()
