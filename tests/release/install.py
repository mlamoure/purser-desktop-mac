#!/usr/bin/env python3
"""Installs the download in the macOS test machines, as a person does, and replaces it by a newer build.

    tests/release/install.py build/release/Purser-1.dmg build/release-next/Purser-1.dmg
    tests/release/install.py --os 27 --quarantine <image> <newer image>

In a fresh machine: the first image is opened, its app copied to Applications and started; it connects
to the synthetic server, signs in, quits, and is signed in when it starts again. Then the second image's
app takes its place, and is still signed in. macOS must not ask for the Keychain at any point, and a
build with a provisioning profile must have the sign-in in the data-protection keychain alone.

--quarantine marks the images and the app as downloaded, so Gatekeeper checks them: only for notarized
apps, and only where the test machine lets this script switch Gatekeeper on (the last line says).
The newer image comes from: scripts/release/build --build-number <higher> --output build/release-next

Nothing is mounted or started on this Mac. The UI tests must be built: scripts/ui does that, or
--build does it here.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tests/ui/vm"), str(ROOT / "tests/ui/server")]
import guest  # noqa: E402
import run  # noqa: E402
import serve  # noqa: E402

LIMIT = 20 * 60
SUITE = "/Users/admin/suite"
# The test machines come with Gatekeeper switched off, and switched on it takes apps of the App Store only.
# This sets what a new Mac has, the App Store and known developers, and prints "on". macOS has no command
# for the second half; the rules can be changed only in a machine without System Integrity Protection.
# In another one everything stays as it is, and this prints "off". The machine is thrown away afterwards.
GATEKEEPER = r"""
set -euo pipefail
case $(csrutil status) in *disabled*) ;; *) echo off; exit ;; esac
sudo -n spctl --global-enable
sudo -n sqlite3 /var/db/SystemPolicyConfiguration/SystemPolicy \
  "update authority set disabled = 0 where label like '%Developer ID%'"
sudo -n killall syspolicyd
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 1
  if [ "$(spctl --status --verbose 2>&1)" = $'assessments enabled\ndeveloper id enabled' ]; then echo on; exit; fi
done
spctl --status --verbose >&2
exit 1
"""
# Prints the build number of the app that is then in Applications, and what Gatekeeper says of the image.
INSTALL = r"""
set -euo pipefail
image='%(image)s'; quarantine='%(quarantine)s'
verdict='not checked'
if [ -n "$quarantine" ]; then
  xattr -w com.apple.quarantine "0081;$(printf %%x "$(date +%%s)");Safari;" "$image"
  ! spctl --assess --type open --context context:primary-signature "$image" 2>/dev/null || verdict=accepted
  [ "$verdict" = accepted ] || verdict=refused
fi
mounted=$(mktemp -d /tmp/purser-image.XXXXXX)
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mounted" "$image"
trap 'hdiutil detach -quiet "$mounted"' EXIT
[ "$(readlink "$mounted/Applications")" = /Applications ]
rm -rf /Applications/Purser.app
ditto "$mounted/Purser.app" /Applications/Purser.app
if [ -n "$quarantine" ]; then
  # As the Finder does it: the copy keeps the mark, and 0100 says that a person put it there. Without
  # that, macOS starts the app from a hidden read-only copy.
  xattr -w com.apple.quarantine "0181;$(printf %%x "$(date +%%s)");Safari;" /Applications/Purser.app
fi
codesign --verify --deep --strict /Applications/Purser.app
[ -z "$quarantine" ] || spctl --assess --type execute -v /Applications/Purser.app >&2
plutil -extract CFBundleVersion raw /Applications/Purser.app/Contents/Info.plist
echo "$verdict"
"""

# Where the sign-in is: prints the app's keychain access group (or nothing), how many items the
# data-protection keychain has in it, and whether the login keychain has one. An item put there and found
# again shows that this looks in the right place. The password is that of every test machine.
KEYCHAIN = r"""
set -euo pipefail
login="$HOME/Library/Keychains/login.keychain-db"
security unlock-keychain -p admin "$login"
security add-generic-password -a control -s control -w control "$login"
security find-generic-password -s control "$login" >/dev/null
security delete-generic-password -s control "$login" >/dev/null 2>&1
group=$(codesign -d --entitlements - --xml /Applications/Purser.app 2>/dev/null |
  plutil -extract keychain-access-groups.0 raw -o - - 2>/dev/null) || group=''
items=$(sqlite3 -readonly "$HOME"/Library/Keychains/*/keychain-2.db \
  "select count(*) from genp where agrp = '$group'")
in_login=no
if security find-generic-password -s io.github.mlamoure.Purser.sign-in "$login" >/dev/null 2>&1; then in_login=yes; fi
printf '%s\n' "$group" "$items" "$in_login"
"""


def keychain_error(machine: guest.Machine) -> str:
    """Nothing when the sign-in is where this build keeps it."""
    group, items, in_login = machine.run(KEYCHAIN).stdout.decode().split("\n")[:3]
    if group:
        right = int(items) == 1 and in_login == "no"
    else:
        right = in_login == "yes"
    return "" if right else f"the sign-in is in the wrong keychain: group '{group}', {items} items, login: {in_login}"


def install_and_test(system: str, info: dict, images: list[Path], quarantine: bool) -> bool:
    folder = run.RESULTS / f"install-macos-{system}"
    with guest.alone(folder.with_suffix(".lock"), f"a macOS {system} install test"):
        started = time.monotonic()
        with guest.throwaway(system, folder / "machine.log", LIMIT) as machine:
            machine.forward({8443: info["https_port"], 8444: info["public_https_port"]})
            gatekeeper = machine.run(GATEKEEPER).stdout.decode().strip() if quarantine else "off"
            builds: list[int] = []
            verdicts: list[str] = []
            for step, (image, test) in enumerate(zip(images, (
                    "testTheFirstInstallSignsInAndStaysSignedIn", "testTheReplacedAppIsStillSignedIn")), 1):
                machine.push(image.parent, [image.name], f"{SUITE}/image-{step}")
                said = machine.run(INSTALL % {"image": f"{SUITE}/image-{step}/{image.name}",
                                              "quarantine": "yes" if quarantine else ""})
                build, verdict = said.stdout.decode().splitlines()
                builds.append(int(build))
                verdicts.append(verdict)
                if builds != sorted(set(builds)):
                    raise SystemExit(f"the second image must have a higher build number: {builds}")
                if not run_test(machine, info, system, folder / str(step), test, builds[-1], quarantine,
                                gatekeeper):
                    return False
                if error := keychain_error(machine):
                    raise SystemExit(error)
        print(f"ok    macOS {system}: build {builds[0]} installed, replaced by {builds[1]}, signed in all along"
              f" ({'marked as downloaded' if quarantine else 'not marked as downloaded'},"
              f" Gatekeeper {gatekeeper}, images {' and '.join(verdicts)},"
              f" {time.monotonic() - started:.0f}s)", flush=True)
        return True


def run_test(machine: guest.Machine, info: dict, system: str, folder: Path, test: str, build: int,
             quarantine: bool, gatekeeper: str) -> bool:
    environment = {"PURSER_SUITE": run.suite(info, system, False),
                   "PURSER_INSTALLED": json.dumps({"build": str(build), "isQuarantined": quarantine,
                                                   "isGatekeeperOn": gatekeeper == "on"})}
    subprocess.run(["rm", "-rf", str(folder)], check=True)
    description, bundles = run.test_run(environment, folder)
    if machine.run(f"test -e {SUITE}/ready", check=False).returncode != 0:
        machine.push(run.PRODUCTS, bundles, SUITE)
        machine.run(f"touch {SUITE}/ready")
    machine.push(folder, [description.name], SUITE)
    log, result = folder / "xcodebuild.log", folder / "result.xcresult"
    with log.open("wb") as out:
        done = machine.run(
            f"cd {SUITE} && rm -rf result.xcresult && xcodebuild test-without-building -xctestrun "
            f"{description.name} -destination 'platform=macOS,arch=arm64' -resultBundlePath result.xcresult "
            f"-test-timeouts-enabled YES -maximum-test-execution-time-allowance 300 "
            f"-collect-test-diagnostics never '-only-testing:{run.TARGET}/InstalledAppTests/{test}' 2>&1",
            check=False, stdout=out)
    if machine.run(f"test -e {SUITE}/result.xcresult", check=False).returncode == 0:
        machine.pull(f"{SUITE}/result.xcresult", folder)
    count, lines = run.failures(result) if result.exists() else (0, [])
    if done.returncode == 0 and count == 1 and not lines and "skipped" not in log.read_text(errors="replace"):
        return True
    print("\n".join([f"FAIL  macOS {system}: {test}", *lines, f"log: {log.relative_to(ROOT)}"]), flush=True)
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("images", nargs=2, type=Path, metavar="image", help="the download, then a newer build of it")
    parser.add_argument("--os", choices=[*guest.SYSTEMS, "all"], default="all", help="default: all")
    parser.add_argument("--quarantine", action="store_true", help="mark the images as downloaded (notarized apps only)")
    parser.add_argument("--build", action="store_true", help="build the UI tests first")
    args = parser.parse_args()
    images = [image.resolve() for image in args.images]
    for image in images:
        if not image.is_file():
            parser.error(f"there is no {image}")
    if args.build:
        subprocess.run(["bash", "-euo", "pipefail", "-c",
                        'source scripts/lib/kit.sh; step project project generate_project; step "build UI tests"'
                        " build-ui xcode -scheme PurserUITests -configuration Debug build-for-testing",
                        "scripts/ui"], cwd=ROOT, check=True)
    info = serve.Server("suite").up()

    def one(system: str) -> bool:
        try:
            return install_and_test(system, info, images, args.quarantine)
        except SystemExit as stopped:
            print(f"FAIL  macOS {system}: {stopped}", flush=True)
            return False

    with ThreadPoolExecutor() as pool:
        return 0 if all(list(pool.map(one, run.systems(args.os)))) else 1


if __name__ == "__main__":
    sys.exit(main())
