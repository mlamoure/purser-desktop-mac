"""Tests of scripts/release/notarize and of what scripts/release/build refuses, with stand-ins for Apple's tools."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
# Answers as Apple's tools do, from files in $FAKE, and notes how it was called.
TOOL = r"""#!/bin/bash
echo "$(basename "$0") $*" >>"$FAKE/calls"
case "$(basename "$0") $*" in
  "xcrun notarytool submit "*) cat "$FAKE/submit" ;;
  "xcrun notarytool info "*) cat "$FAKE/info" ;;
  "xcrun notarytool log "*) echo "the binary is not signed" ;;
  "xcrun notarytool wait "*) cp "$FAKE/after-wait" "$FAKE/info" ;;
  "xcrun stapler validate "*) [ -e "$FAKE/stapled" ] ;;
  "xcrun stapler staple "*) touch "$FAKE/stapled"; echo ticket >>"${!#}" ;;
  "spctl "*) [ ! -e "$FAKE/refused" ] ;;
  "codesign "*) echo "Authority=$(cat "$FAKE/authority")" >&2 ;;
esac
"""


@unittest.skipUnless(shutil.which("plutil"), "plutil exists on macOS only")
class Notarize(unittest.TestCase):
    def setUp(self):
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        for tool in ("xcrun", "spctl", "codesign"):
            (self.folder / tool).write_text(TOOL)
            (self.folder / tool).chmod(0o755)
        self.image = self.folder / "Purser-1.dmg"
        self.image.write_text("an image")
        (self.folder / "Purser.app").mkdir()
        (self.folder / "key.p8").write_text("not a key")
        self.say(authority="Developer ID Application: Example", submit=json.dumps({"id": "an-id"}))

    def say(self, **files: str) -> None:
        for name, text in files.items():
            (self.folder / name.replace("_", "-")).write_text(text)

    def state(self, status: str) -> str:
        return json.dumps({"id": "an-id", "status": status})

    def notarize(self, *arguments: str, key: str = "key.p8") -> subprocess.CompletedProcess:
        environment = {**os.environ, "PATH": f"{self.folder}:{os.environ['PATH']}", "FAKE": str(self.folder),
                       "PURSER_NOTARY_KEY_FILE": str(self.folder / key), "PURSER_NOTARY_KEY_ID": "KEY",
                       "PURSER_NOTARY_ISSUER_ID": "ISSUER"}
        return subprocess.run([ROOT / "scripts/release/notarize", *arguments, self.image], env=environment,
                              capture_output=True, text=True)

    def calls(self) -> str:
        return (self.folder / "calls").read_text() if (self.folder / "calls").exists() else ""

    def test_the_steps_hours_apart(self):
        done = self.notarize("submit")
        self.assertEqual((done.returncode, done.stderr), (0, ""))
        self.assertIn("sent  an-id", done.stdout)

        self.say(info=self.state("In Progress"))
        for step in ("status", "finish"):
            done = self.notarize(step)
            self.assertEqual(done.returncode, 3)
            self.assertIn("In Progress  an-id", done.stdout)
        self.assertNotIn("stapler", self.calls())

        self.say(info=self.state("Accepted"))
        self.assertEqual(self.notarize("status").returncode, 0)
        done = self.notarize("finish")
        self.assertEqual((done.returncode, done.stderr), (0, ""))
        self.assertIn("Gatekeeper accepts the image", done.stdout)
        self.assertIn("Gatekeeper accepts the app", done.stdout)
        # Again, with the ticket already in the image.
        self.assertEqual(self.notarize("finish").returncode, 0)
        self.assertEqual(self.calls().count("stapler staple"), 1)

    def test_an_image_is_not_sent_twice(self):
        self.notarize("submit")
        done = self.notarize("submit")
        self.assertEqual(done.returncode, 1)
        self.assertIn("sent before, as an-id", done.stderr)
        self.assertEqual(self.calls().count("notarytool submit"), 1)

    def test_waiting(self):
        self.notarize("submit")
        self.say(info=self.state("In Progress"), after_wait=self.state("Accepted"))
        self.assertEqual(self.notarize("finish", "--wait", "30").returncode, 0)
        self.assertIn("notarytool wait an-id --timeout 30m", self.calls())

    def test_a_refusal_shows_apple_s_log(self):
        self.notarize("submit")
        self.say(info=self.state("Invalid"))
        done = self.notarize("finish")
        self.assertEqual(done.returncode, 1)
        self.assertIn("the binary is not signed", done.stderr)
        self.assertNotIn("stapler", self.calls())

    def test_another_image_of_the_same_name_gets_no_ticket(self):
        self.notarize("submit")
        self.image.write_text("made again")
        self.say(info=self.state("Accepted"))
        done = self.notarize("finish")
        self.assertEqual(done.returncode, 1)
        self.assertIn("not the one that was sent", done.stderr)
        self.assertNotIn("stapler staple", self.calls())

    def test_gatekeeper_has_the_last_word(self):
        self.notarize("submit")
        self.say(info=self.state("Accepted"), refused="")
        done = self.notarize("finish")
        self.assertEqual(done.returncode, 1)
        self.assertIn("Gatekeeper refuses the image", done.stderr)

    def test_what_is_not_sent(self):
        self.assertIn("App Store Connect API key", self.notarize("submit", key="none.p8").stderr)
        self.say(authority="")
        self.assertIn("not signed with a Developer ID", self.notarize("submit").stderr)
        self.assertNotIn("notarytool", self.calls())


class Build(unittest.TestCase):
    def test_without_a_signing_identity_it_stops_with_one_sentence(self):
        environment = {key: value for key, value in os.environ.items() if not key.startswith("PURSER")}
        done = subprocess.run([ROOT / "scripts/release/build"], env=environment, capture_output=True, text=True)
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertRegex(done.stderr, r"\Aerror: PURSER_SIGN_KEY_FILE [^\n]+\n\Z")

    def test_an_unsigned_image_is_never_sent(self):
        done = subprocess.run([ROOT / "scripts/release/build", "--unsigned", "--notarize"], capture_output=True, text=True)
        self.assertEqual(done.returncode, 2)


if __name__ == "__main__":
    unittest.main()
