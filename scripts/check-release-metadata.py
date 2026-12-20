#!/usr/bin/env python3
"""Check that the host and widgets describe one release without building or signing."""
from pathlib import Path
import plistlib
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
PLISTS = (
    "Resources/Info.plist",
    "Widgets/HostInfo.plist",
    "Widgets/Info.plist",
    "Widgets/DayPlanInfo.plist",
)

versions = {}
for path in PLISTS:
    with (ROOT / path).open("rb") as source:
        plist = plistlib.load(source)
    versions[path] = (str(plist["CFBundleShortVersionString"]), str(plist["CFBundleVersion"]))

version, build = versions[PLISTS[0]]
if set(versions.values()) != {(version, build)}:
    sys.exit("App and widget versions disagree: " + repr(versions))
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch(r"[1-9][0-9]*", build):
    sys.exit(f"Expected X.Y.Z and a positive integer build, got {version} ({build})")
if not re.search(
    rf"^## (?:\[)?{re.escape(version)}(?:\]|\s|$)",
    (ROOT / "CHANGELOG.md").read_text(encoding="utf-8"),
    re.MULTILINE,
):
    sys.exit(f"Add the version {version} to CHANGELOG.md")
print(f"SimpleNotes {version} (build {build}): app, widgets and changelog match.")
