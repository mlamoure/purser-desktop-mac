"""Tests of what the app's own tests may do."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class Preferences(unittest.TestCase):
    def test_no_test_keeps_its_preferences_on_disk(self):
        """Those of a name belong to everything the person runs: two test runs at the same time
        change each other's, and every run leaves files in ~/Library/Preferences."""
        found = [
            f"{path.relative_to(ROOT)}: use MemoryDefaults()"
            for path in sorted((ROOT / "tests/app").rglob("*.swift"))
            if re.search(r"\bsuiteName:|UserDefaults\.standard\.set", path.read_text())
        ]
        self.assertEqual(found, [])


if __name__ == "__main__":
    unittest.main()
