#!/usr/bin/env python3
"""Checks the texts: every one that the program asks for is there in every language, with the same places for values, and none
is left over. tools/words.py"""
import json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOGUE = ROOT / "Pwnger" / "Localizable.xcstrings"
LANGUAGES = {"en", "ru", "es", "hi", "ar", "zh-Hans", "fr", "pt", "uk", "cs", "de", "vi", "ja", "sw", "it"}


def values(unit):
    """What a text takes, by its place."""
    found = re.findall(r"%(?:(\d+)\$)?(lld|@)", unit.replace("%%", ""))
    return sorted((int(place) if place else n + 1, kind) for n, (place, kind) in enumerate(found))


def units(entry):
    """The texts of one language: a single one, or one for each kind of number."""
    if "stringUnit" in entry:
        return [entry["stringUnit"]["value"]]
    return [one["stringUnit"]["value"] for one in entry["variations"]["plural"].values()]


def main():
    strings = json.loads(CATALOGUE.read_text())["strings"]
    code = "\n".join(path.read_text() for path in sorted((ROOT / "Pwnger").glob("*.swift")))
    wrong = []
    for asked in set(re.findall(r'said\("([a-z0-9_]+)"', code)) - set(strings):
        wrong.append(f"{asked}: asked for, but there is no such text")
    literals = set(re.findall(r'"([a-z0-9_]+)"', code))
    for key, entry in strings.items():
        if key not in literals:
            wrong.append(f"{key}: nobody asks for it")
        there = entry.get("localizations", {})
        if set(there) != LANGUAGES:
            wrong.append(f"{key}: in {', '.join(sorted(there))} only")
        if len({tuple(values(unit)) for one in there.values() for unit in units(one)}) > 1:
            wrong.append(f"{key}: the languages take different values")
    print("\n".join(sorted(wrong)) or f"texts match: {len(strings)}")
    sys.exit(bool(wrong))


main()
