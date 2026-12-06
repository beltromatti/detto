#!/usr/bin/env python3
"""Check that translations use valid keys and preserve format arguments."""
import json
from pathlib import Path
import re
import subprocess

RESOURCES = Path(__file__).resolve().parents[1] / "Resources"
FORMAT_ARGUMENT = re.compile(r"%(?:\d+\$)?@")

def read(path):
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))

reference = read(RESOURCES / "en.lproj" / "Localizable.strings")
for directory in sorted(RESOURCES.glob("*.lproj")):
    table = read(directory / "Localizable.strings")
    unknown = table.keys() - reference.keys()
    if unknown:
        raise SystemExit(f"{directory.name}: keys missing in English: {sorted(unknown)}")
    if directory.name == "it.lproj" and (missing := reference.keys() - table.keys()):
        raise SystemExit(f"{directory.name}: missing keys: {sorted(missing)}")
    for key, translation in table.items():
        if len(FORMAT_ARGUMENT.findall(translation)) != len(FORMAT_ARGUMENT.findall(reference[key])):
            raise SystemExit(f"{directory.name}: format arguments differ for {key}")
    plist = directory / "InfoPlist.strings"
    if plist.exists():
        subprocess.run(["plutil", "-lint", "-s", str(plist)], check=True)
    print(f"{directory.name}: {len(table)} localized strings")
