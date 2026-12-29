"""Tests of scripts/release/clean-image: the app in the download must carry no Finder information."""

import importlib.machinery
import importlib.util
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/release/clean-image"
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("clean_image", str(SCRIPT))
clean_image = importlib.util.module_from_spec(importlib.util.spec_from_loader("clean_image", loader))
loader.exec_module(clean_image)


class CleanImage(unittest.TestCase):
    def setUp(self):
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.image = self.folder / "plain.dmg"

    def run_script(self) -> subprocess.CompletedProcess:
        return subprocess.run([SCRIPT, self.image], capture_output=True, text=True)

    @unittest.skipUnless(shutil.which("hdiutil"), "hdiutil exists on macOS only")
    def test_every_position_goes_and_nothing_else_changes(self):
        source = self.folder / "source"
        # Enough names for a catalog of several nodes.
        for number in range(12):
            (source / f"Folder {number}").mkdir(parents=True)
            for file in range(25):
                (source / f"Folder {number}/a file with a long name, number {file}").write_text("content\n")
        (source / "Applications").symlink_to("/Applications")
        subprocess.run(["hdiutil", "makehybrid", "-quiet", "-hfs", "-o", self.image, source], check=True)
        before = self.image.read_bytes()
        entries = 1 + 12 + 12 * 25 + 1

        done = self.run_script()

        self.assertEqual((done.returncode, done.stderr), (0, ""))
        after = self.image.read_bytes()
        changed = [at for at, (old, new) in enumerate(zip(before, after, strict=True)) if old != new]
        self.assertEqual(len(changed), entries * 4)
        self.assertEqual({(before[at], after[at]) for at in changed}, {(0xFF, 0)})
        self.assertEqual(clean_image.clean(bytearray(after)), 0)

    def test_an_image_without_a_volume_fails(self):
        self.image.write_bytes(bytes(1 << 16))
        done = self.run_script()
        self.assertEqual((done.returncode, done.stderr), (1, "error: there is no HFS+ volume in this image\n"))


if __name__ == "__main__":
    unittest.main()
