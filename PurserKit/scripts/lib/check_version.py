"""Checks that one server release is named everywhere.

    check_version.py                          # api/openapi.json is that of a release
    check_version.py <Version.xcconfig>       # and an app that uses this package supports it

The release is info.version of this package's api/openapi.json, a CalVer (YYYY.M.PATCH). An app's
version is the release it supports, written only in that file.
"""

import json
import re
import sys
from pathlib import Path

API = Path(__file__).resolve().parents[2] / "api" / "openapi.json"
CALVER = re.compile(r"[1-9]\d{3}\.([1-9]|1[0-2])\.(0|[1-9]\d*)")
BUILD = re.compile(r"[1-9]\d*")


def settings(text: str) -> dict[str, str]:
    lines = (line.split("//")[0] for line in text.splitlines())
    pairs = (line.split("=", 1) for line in lines if "=" in line)
    return {name.strip(): value.strip() for name, value in pairs}


def release_problems(api_version: str) -> list[str]:
    if CALVER.fullmatch(api_version):
        return []
    return [f"info.version is not YYYY.M.PATCH: '{api_version}'"]


def problems(config: str, api_version: str) -> list[str]:
    values = settings(config)
    version = values.get("MARKETING_VERSION", "")
    build = values.get("CURRENT_PROJECT_VERSION", "")
    found = []
    if not CALVER.fullmatch(version):
        found.append(f"MARKETING_VERSION is not YYYY.M.PATCH: '{version}'")
    elif version != api_version:
        found.append(f"MARKETING_VERSION is {version}, but PurserKit is for release {api_version}")
    if not BUILD.fullmatch(build):
        found.append(f"CURRENT_PROJECT_VERSION is not a whole number from 1: '{build}'")
    return found


def main(arguments: list[str]) -> int:
    api_version = json.loads(API.read_text(encoding="utf-8"))["info"]["version"]
    found = [f"{API}:1: error: {problem}" for problem in release_problems(api_version)]
    for config in arguments:
        text = Path(config).read_text(encoding="utf-8")
        found += [f"{config}:1: error: {problem}" for problem in problems(text, api_version)]
    print("\n".join(found))
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
