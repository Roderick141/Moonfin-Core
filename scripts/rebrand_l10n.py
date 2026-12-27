#!/usr/bin/env python3
"""Puts the Media M8 name into the translations.

Weblate and upstream keep writing "Moonfin", so run this again after merging
upstream, then run flutter gen-l10n. On a conflict in lib/l10n, take
upstream's side first. Running it twice changes nothing.
"""
import glob
import re

NAME = "Media M8"

# These name the upstream project, its server repo or a real folder on disk.
KEEP_KEYS = {
    "sourceCodeUrl",
    "downloadsVisibleToOtherApps",
    "saveToDownloadsFolderDescription",
    "settingsSupportMoonfin",
    "settingsPrivacyPolicySubtitle",
    "settingsCheckForUpdatesSubtitle",
}

# M8 is read "mate", which ends in a vowel, so Korean particles change.
KOREAN = {"이": "가", "을": "를", "은": "는", "과": "와"}

ENTRY = re.compile(r'^((\s*)"([^"@][^"]*)":\s*")((?:[^"\\]|\\.)*)(".*)$')
INDENT = re.compile(r'^(\s*)"')


def rename(text, locale):
    if locale == "ko":
        text = re.sub(
            r"Moonfin([이을은과])(?=[\s,.]|$)",
            lambda m: NAME + KOREAN[m[1]],
            text,
        )
    joiner = ":" if locale == "fi" else "-"
    # A case ending glued to the name reads better set apart: Moonfinu, M8-u.
    # Latin only, since other scripts already stand out from the name.
    text = re.sub(
        r"[Mm]oonfin(?!s\b)([a-zà-ž]+)",
        lambda m: f"{NAME}{joiner}{m[1]}",
        text,
    )
    return re.sub(r"[Mm]oonfin", NAME, text)


def main():
    changed = 0
    for path in sorted(glob.glob("lib/l10n/app_*.arb")):
        locale = re.match(r"app_([a-z]+)", path.rsplit("/", 1)[1])[1]
        with open(path, encoding="utf-8", newline="") as f:
            lines = f.read().split("\n")
        # Deeper lines are notes for translators, which upstream owns.
        indent = next(m[1] for m in map(INDENT.match, lines) if m)
        for i, line in enumerate(lines):
            m = ENTRY.match(line)
            if not m or m[2] != indent or m[3] in KEEP_KEYS:
                continue
            value = rename(m[4], locale)
            if value != m[4]:
                lines[i] = m[1] + value + m[5]
                changed += 1
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write("\n".join(lines))
    print(f"{changed} strings changed")


if __name__ == "__main__":
    main()
