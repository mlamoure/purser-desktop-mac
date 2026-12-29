import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/lib"))
import notices  # noqa: E402

PAGES = ROOT / "App/Purser/Help/Purser.help/Contents/Resources/en.lproj"


@unittest.skipUnless(shutil.which("hiutil"), "hiutil, which makes the index, exists on macOS only")
class HelpIndexTests(unittest.TestCase):
    """The index the build makes: Help Viewer finds a topic by what is in it."""

    def test_every_page_is_found_by_its_anchor(self):
        with tempfile.TemporaryDirectory() as folder:
            index = Path(folder) / "Purser.cshelpindex"
            hiutil = ["hiutil", "-I", "corespotlight"]
            subprocess.run([*hiutil, "-Caf", index, "-s", "en", "-l", "en", PAGES], check=True)
            said = subprocess.run([*hiutil, "-A", "-f", index], check=True, capture_output=True, text=True)
        wanted = {page.stem for page in PAGES.rglob("*.html")}
        self.assertGreater(len(wanted), 10)
        self.assertEqual(set(said.stdout.split()), wanted)


class NoticesTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.packages = self.folder / "SourcePackages"

    def package(self, name, files, kind="remoteSourceControl"):
        checkout = self.packages / "checkouts" / name
        checkout.mkdir(parents=True)
        for file, text in files.items():
            (checkout / file).write_text(text)
        return {"packageRef": {"kind": kind, "name": name, "identity": name.lower()}, "subpath": name,
                "state": {"checkoutState": {"version": "1.2.3"}}}

    def write(self, *dependencies):
        state = {"object": {"dependencies": list(dependencies)}}
        (self.packages / "workspace-state.json").write_text(json.dumps(state))

    def test_each_package_with_its_licence_and_notice(self):
        self.write(self.package("Zeta", {"LICENSE.txt": "Zeta's terms", "NOTICE.txt": "Zeta's notice"}),
                   self.package("alpha", {"LICENSE": "Alpha's terms", "README.md": "not this"}),
                   self.package("Own", {}, kind="fileSystem"),
                   self.package("purser-kit-swift", {"LICENSE": "The app's own terms"}))
        products = self.folder / "Build/Products"
        products.mkdir(parents=True)
        text = notices.notices(notices.packages(notices.packages_folder(products)))
        self.assertLess(text.index("alpha 1.2.3"), text.index("Zeta 1.2.3"))
        for words in ("Alpha's terms", "Zeta's terms", "Zeta's notice"):
            self.assertIn(words, text)
        self.assertNotIn("not this", text)
        self.assertNotIn("Own", text)
        self.assertNotIn("The app's own terms", text)

    def test_a_package_without_a_licence_fails(self):
        self.write(self.package("Bare", {"NOTICE": "only a notice"}))
        with self.assertRaisesRegex(SystemExit, "Bare has no licence file"):
            notices.notices(notices.packages(self.packages.parent / "SourcePackages"))


if __name__ == "__main__":
    unittest.main()
