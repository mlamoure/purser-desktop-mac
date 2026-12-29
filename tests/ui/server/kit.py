"""Where the checkout of PurserKit is, whose synthetic answers these tools read and record.

    PURSERKIT_PATH=../purser-kit-swift python3 tests/ui/server/record.py

What is recorded goes into that repository, by a pull request of its own. Never into the pinned
copy in build/, which the next pin replaces: so the path has to be given.
"""

from __future__ import annotations

import os
from pathlib import Path


def checkout(given: str | None) -> Path:
    if not given:
        raise SystemExit("Set PURSERKIT_PATH to your checkout of purser-kit-swift: "
                         "the recorded answers are kept there.")
    folder = Path(given).resolve()
    if not (folder / "Sources/PurserKit/Synthetic/Fixtures").is_dir():
        raise SystemExit(f"PURSERKIT_PATH is no checkout of purser-kit-swift: {given}")
    return folder


CHECKOUT = checkout(os.environ.get("PURSERKIT_PATH"))
FIXTURES = CHECKOUT / "Sources" / "PurserKit" / "Synthetic" / "Fixtures"
