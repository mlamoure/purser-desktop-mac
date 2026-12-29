"""Tests of scripts/release/check-app and entitlements: a release with other entitlements, without the hardened
runtime or with a provisioning profile that is not its own fails."""

import datetime
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WANTED = plistlib.loads((ROOT / "App/Config/Purser.entitlements").read_bytes())


@unittest.skipUnless(shutil.which("codesign"), "codesign exists on macOS only")
class CheckApp(unittest.TestCase):
    """A small app of the system's /usr/bin/true, signed ad hoc. It is never started."""

    def setUp(self):
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.app = self.folder / "Example.app"
        (self.app / "Contents/MacOS").mkdir(parents=True)
        shutil.copyfile("/usr/bin/true", self.app / "Contents/MacOS/Example")
        (self.app / "Contents/MacOS/Example").chmod(0o755)
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps(
            {"CFBundleExecutable": "Example", "CFBundleIdentifier": "com.example.app", "CFBundlePackageType": "APPL"}))

    def check(self, entitlements: dict, *options: str) -> subprocess.CompletedProcess:
        file = self.folder / "entitlements"
        file.write_bytes(plistlib.dumps(entitlements))
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", file, *options, self.app],
                       check=True, capture_output=True)
        return self.run_check()

    def run_check(self) -> subprocess.CompletedProcess:
        return subprocess.run([ROOT / "scripts/release/check-app", self.app], capture_output=True, text=True)

    def test_the_list_and_the_hardened_runtime_pass(self):
        done = self.check(WANTED, "--options", "runtime")
        self.assertEqual((done.returncode, done.stderr), (0, ""))

    def test_without_the_hardened_runtime_it_fails(self):
        done = self.check(WANTED)
        self.assertEqual(done.returncode, 1)
        self.assertIn("hardened runtime", done.stderr)

    def test_one_entitlement_too_many_or_too_few_fails(self):
        for name in ("com.apple.security.get-task-allow", "com.apple.security.cs.disable-library-validation"):
            with self.subTest(name):
                done = self.check({**WANTED, name: True}, "--options", "runtime")
                self.assertEqual(done.returncode, 1)
                self.assertIn(f"> {name} true", done.stderr)
        for name in WANTED:
            with self.subTest(name):
                fewer = {key: value for key, value in WANTED.items() if key != name}
                done = self.check(fewer, "--options", "runtime")
                self.assertEqual(done.returncode, 1)
                self.assertIn(f"< {name} true", done.stderr)

    def test_a_value_that_is_not_the_list_s_fails(self):
        done = self.check({**WANTED, "com.apple.security.print": False}, "--options", "runtime")
        self.assertEqual(done.returncode, 1)
        self.assertIn("> com.apple.security.print false", done.stderr)

    def test_an_app_changed_after_signing_fails(self):
        self.check(WANTED, "--options", "runtime")
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "Example"}))
        done = self.run_check()
        self.assertEqual(done.returncode, 1)
        self.assertIn("signature is not valid", done.stderr)

    def test_code_that_the_release_does_not_sign_fails(self):
        self.check(WANTED, "--options", "runtime")
        (self.app / "Contents/Frameworks/Other.framework").mkdir(parents=True)
        done = self.run_check()
        self.assertEqual(done.returncode, 1)
        self.assertIn("Other.framework", done.stderr)

    def test_a_profile_in_an_ad_hoc_app_fails(self):
        (self.app / "Contents/embedded.provisionprofile").write_bytes(b"a profile")
        done = self.check(WANTED, "--options", "runtime")
        self.assertEqual(done.returncode, 1)
        self.assertIn("no certificate in its signature", done.stderr)


@unittest.skipUnless(shutil.which("security"), "security exists on macOS only")
class Entitlements(unittest.TestCase):
    """With a profile like Apple's, signed by a certificate made here. No keychain is used."""

    ADDED = {"com.apple.application-identifier": "ABCDE12345.com.example.app",
             "com.apple.developer.team-identifier": "ABCDE12345",
             "keychain-access-groups": ["ABCDE12345.com.example.app"]}

    @classmethod
    def setUpClass(cls):
        cls.folder = Path(cls.enterClassContext(tempfile.TemporaryDirectory())).resolve()
        cls.openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "key.pem", "-out", "cert.pem",
                    "-subj", "/CN=Example", "-days", "2")
        cls.openssl("x509", "-in", "cert.pem", "-outform", "DER", "-out", "cert.der")
        cls.certificate = (cls.folder / "cert.der").read_bytes()

    @classmethod
    def openssl(cls, *arguments: str) -> None:
        subprocess.run(["/usr/bin/openssl", *arguments], cwd=cls.folder, check=True, capture_output=True)

    def run_with(self, bundle: str = "com.example.app", **changes) -> subprocess.CompletedProcess:
        profile = {
            "ApplicationIdentifierPrefix": ["ABCDE12345"], "Platform": ["OSX"], "ProvisionsAllDevices": True,
            "DeveloperCertificates": [self.certificate],
            "ExpirationDate": datetime.datetime.now(datetime.UTC).replace(tzinfo=None) + datetime.timedelta(days=1),
            "Entitlements": {"com.apple.application-identifier": "ABCDE12345.com.example.app",
                             "com.apple.developer.team-identifier": "ABCDE12345",
                             "keychain-access-groups": ["ABCDE12345.*"]}, **changes}
        (self.folder / "profile.plist").write_bytes(plistlib.dumps(profile))
        self.openssl("smime", "-sign", "-nodetach", "-binary", "-in", "profile.plist", "-signer", "cert.pem",
                     "-inkey", "key.pem", "-outform", "DER", "-out", "profile")
        # scripts/release/build runs it with the system's Python, which is an old one.
        return subprocess.run(["/usr/bin/python3", ROOT / "scripts/release/entitlements", bundle,
                               self.folder / "profile", self.folder / "cert.der"], capture_output=True)

    def assertRefused(self, words: str, done: subprocess.CompletedProcess) -> None:
        self.assertEqual((done.returncode, done.stdout), (1, b""))
        self.assertIn(words, done.stderr.decode())

    def check_release(self, entitlements: dict, has_profile: bool = True) -> subprocess.CompletedProcess:
        """scripts/release/check-app on an app that says it is signed with the certificate made here. It is
        signed ad hoc; a stand-in for codesign adds what a real signature would say. It is never started."""
        self.assertEqual(self.run_with().returncode, 0)
        app = self.folder / "Example.app"
        shutil.rmtree(app, ignore_errors=True)
        (app / "Contents/MacOS").mkdir(parents=True)
        shutil.copyfile("/usr/bin/true", app / "Contents/MacOS/Example")
        (app / "Contents/MacOS/Example").chmod(0o755)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(
            {"CFBundleExecutable": "Example", "CFBundleIdentifier": "com.example.app", "CFBundlePackageType": "APPL"}))
        if has_profile:
            shutil.copyfile(self.folder / "profile", app / "Contents/embedded.provisionprofile")
        (self.folder / "entitlements").write_bytes(plistlib.dumps(entitlements))
        subprocess.run(["codesign", "--force", "--sign", "-", "--options", "runtime", "--entitlements",
                        self.folder / "entitlements", app], check=True, capture_output=True)
        tools = self.folder / "tools"
        tools.mkdir(exist_ok=True)
        (tools / "codesign").write_text(f"""#!/bin/bash
case "$*" in
  *--extract-certificates*) cp '{self.folder}/cert.der' cert0 ;;
  *-dvv*) /usr/bin/codesign "$@"; echo 'Authority=Developer ID Application: Example' >&2 ;;
  *) exec /usr/bin/codesign "$@" ;;
esac
""")
        (tools / "codesign").chmod(0o755)
        return subprocess.run([ROOT / "scripts/release/check-app", app], capture_output=True, text=True,
                              env={**os.environ, "PATH": f"{tools}:{os.environ['PATH']}"})

    def test_a_release_with_its_keychain_passes(self):
        done = self.check_release({**WANTED, **self.ADDED})
        self.assertEqual((done.returncode, done.stderr), (0, ""))

    def test_a_release_whose_sign_in_would_go_to_the_login_keychain_fails(self):
        done = self.check_release(WANTED, has_profile=False)
        self.assertEqual(done.returncode, 1)
        self.assertIn("its sign-in would go to the login keychain", done.stderr)
        # The profile alone is not enough: the app must claim the access group, and that one only.
        without = {key: value for key, value in self.ADDED.items() if key != "keychain-access-groups"}
        done = self.check_release({**WANTED, **without})
        self.assertEqual(done.returncode, 1)
        self.assertIn('< keychain-access-groups ["ABCDE12345.com.example.app"]', done.stderr)
        done = self.check_release({**WANTED, **self.ADDED, "keychain-access-groups": ["ABCDE12345.*"]})
        self.assertEqual(done.returncode, 1)
        self.assertIn('> keychain-access-groups ["ABCDE12345.*"]', done.stderr)

    def test_the_app_s_own_and_exactly_three_more(self):
        done = self.run_with()
        self.assertEqual((done.returncode, done.stderr), (0, b""))
        self.assertEqual(plistlib.loads(done.stdout), {**WANTED, **self.ADDED})

    def test_a_profile_for_something_else_is_refused(self):
        self.assertRefused("is not for com.example.other", self.run_with("com.example.other"))
        self.assertRefused("another signing certificate", self.run_with(DeveloperCertificates=[b"another"]))
        self.assertRefused("expired on 2020-01-02", self.run_with(ExpirationDate=datetime.datetime(2020, 1, 2)))
        self.assertRefused("not a Developer ID profile", self.run_with(ProvisionsAllDevices=False))
        self.assertRefused("access group", self.run_with(Entitlements={
            **self.ADDED, "keychain-access-groups": ["ABCDE12345.com.example.other"]}))


if __name__ == "__main__":
    unittest.main()
