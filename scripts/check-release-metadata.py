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
records = {}
for path in PLISTS:
    with (ROOT / path).open("rb") as source:
        plist = plistlib.load(source)
    records[path] = plist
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
# knota is the public name. These original technical identities are part of
# the on-disk and WidgetKit compatibility contract, not stale branding.
for host_path in PLISTS[:2]:
    host = records[host_path]
    if host.get("CFBundleDisplayName") != "knota" or host.get("CFBundleName") != "knota":
        sys.exit(f"Wrong visible name in {host_path}")
    if host.get("CFBundleIdentifier") != "io.github.kip0vv.SimpleNotes":
        sys.exit(f"Host identity changed in {host_path}")
    schemes = [scheme for kind in host.get("CFBundleURLTypes", []) for scheme in kind.get("CFBundleURLSchemes", [])]
    if "simplenotes" not in schemes:
        sys.exit(f"Legacy note links not registered in {host_path}")
    services = host.get("NSServices", [])
    if not any(s.get("NSMenuItem", {}).get("default") == "Новая заметка в knota" and s.get("NSPortName") == "SimpleNotes" and s.get("NSMessage") == "newNoteService" for s in services):
        sys.exit(f"Quick-note service registration does not match in {host_path}")
for widget_path in PLISTS[1:]:
    if records[widget_path].get("SimpleNotesAppGroup") != "$(DEVELOPMENT_TEAM).io.github.kip0vv.SimpleNotes":
        sys.exit(f"App Group changed in {widget_path}")
print(f"knota {version} (build {build}): app, widgets and changelog match.")
