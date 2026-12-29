import base64
import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ui" / "vm"))
import saved_state  # noqa: E402

KEY = bytes(range(16))


def encrypted(data: bytes) -> bytes:
    data += b"\0" * (-len(data) % 16)
    return subprocess.run(["/usr/bin/openssl", "enc", "-aes-128-cbc", "-nopad", "-K", KEY.hex(), "-iv", "0" * 32],
                          input=data, capture_output=True, check=True).stdout


class SavedStateTests(unittest.TestCase):
    """The search for personal data is only worth something if it would find some."""

    def test_it_finds_what_is_packed_and_encrypted(self):
        table = base64.b64encode(json.dumps({"selected": ["Example Cafe"]}).encode()).decode()
        page = plistlib.dumps({"$objects": [json.dumps({"page": table}).encode(), "-12.34"]},
                              fmt=plistlib.FMT_BINARY)
        body = encrypted(b"\0\0\0\7header!" + page)
        record = b"NSCR1000" + (3).to_bytes(4, "big") + (len(body) + 16).to_bytes(4, "big") + body
        with tempfile.TemporaryDirectory() as folder:
            state = Path(folder) / "Saved Application State" / "0A1B.savedState"
            state.mkdir(parents=True)
            mapping = [{"protected": {"signingIdentifier": "com.example.other"}}, "FFFF",
                       {"protected": {"signingIdentifier": saved_state.APP}}, "0A1B"]
            (state.parent / "ApplicationMapping.plist").write_bytes(plistlib.dumps(mapping))
            other = state.parent / "FFFF.savedState"
            other.mkdir()
            (other / "windows.plist").write_bytes(plistlib.dumps([{"NSTitle": "Somebody else's"}]))
            (state / "windows.plist").write_bytes(
                plistlib.dumps([{"NSWindowID": 3, "NSDataKey": KEY, "NSTitle": "Savings"}]))
            (state / "data.data").write_bytes(record * 2)
            found = saved_state.everything(Path(folder))
        for words in ("Example Cafe", "-12.34", "Savings", "# 1 windows, 2 records read"):
            self.assertIn(words, found)
        self.assertNotIn("Somebody", found)

    def test_nothing_saved_says_nothing(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(saved_state.everything(Path(folder)), "\n")

    def test_it_forgets_the_apps_state_and_nobody_elses(self):
        with tempfile.TemporaryDirectory() as folder:
            library = Path(folder)
            files = {}
            for app in (saved_state.APP, "com.example.other"):
                own = library / "Containers" / app / "Data" / "Library"
                files[app] = [own / "Saved Application State" / f"{app}.savedState" / "windows.plist",
                              own / "Preferences" / f"{app}.plist"]
                for file in files[app]:
                    file.parent.mkdir(parents=True)
                    file.write_bytes(plistlib.dumps([]))
            said = saved_state.forget(library)
            self.assertEqual(said, "forgotten: 1 folders of windows, 1 of preferences\n")
            self.assertEqual([file.exists() for file in files[saved_state.APP]], [False, False])
            self.assertEqual([file.exists() for file in files["com.example.other"]], [True, True])

    def test_a_persons_mac_is_never_made_to_forget(self):
        with mock.patch.object(saved_state.subprocess, "run") as run:
            run.return_value.stdout = "0\n"
            with self.assertRaises(RuntimeError):
                saved_state.forget_here(Path("/nowhere"))
            self.assertEqual(run.call_count, 1)  # only the question


if __name__ == "__main__":
    unittest.main()
