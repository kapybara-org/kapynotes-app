#!/usr/bin/env python3
#
# Store release's check that a notes file holds only characters the stores take.
#
#   packaging/store_text.py <label> <file>
#
# App Store Connect refuses a text holding a character it won't take, and says
# so only when the text is sent: on 27 Dec 2026, build 108 of 1.37.0 was built,
# uploaded and processed, and then its What to Test came back with "Text for
# whatsNew contains invalid characters: '[☰]'" (409,
# ENTITY_ERROR.ATTRIBUTE.INVALID.INVALID_TEXT). The verify job runs this on
# every notes file, so such a text fails in seconds, before anything is built.
#
# Refused: symbols that aren't letters, digits or punctuation (Unicode's
# "other symbol", which holds ☰, ⌘, ⇧, dingbats and emoji), except the few that
# print as ordinary text; maths symbols past Latin-1, such as arrows, except the
# minus sign; emoji modifiers and joiners; variation selectors; private-use,
# unassigned and surrogate code points; and control characters other than a
# newline, a carriage return or a tab. Letters with accents, typographic
# quotes and dashes, the bullet and the ellipsis stay allowed: the stores have
# taken them in earlier releases.

import sys
import unicodedata

ALLOWED_SYMBOLS = frozenset("©®™°−\t\r")
REFUSED_CATEGORIES = {"So", "Co", "Cn", "Cs"}


def refused(text):
    """[(line, column, character)] for each character the stores won't take."""
    found = []
    for line_number, line in enumerate(text.split("\n"), start=1):
        for column, char in enumerate(line, start=1):
            if char in ALLOWED_SYMBOLS:
                continue
            category = unicodedata.category(char)
            if (category in REFUSED_CATEGORIES
                    or (category == "Sm" and ord(char) > 0xFF)
                    or category == "Cc"
                    or char == "\u200d"
                    or 0xFE00 <= ord(char) <= 0xFE0F
                    or 0x1F3FB <= ord(char) <= 0x1F3FF
                    or 0xE0000 <= ord(char) <= 0xE007F):
                found.append((line_number, column, char))
    return found


def describe(char):
    name = unicodedata.name(char, "unnamed")
    shown = char if unicodedata.category(char) not in ("Cc", "Cf", "Cn", "Cs", "Co") else ""
    return f"U+{ord(char):04X} {name}" + (f" ({shown})" if shown and not char.isspace() else "")


def main(argv):
    if len(argv) != 3:
        raise SystemExit("usage: packaging/store_text.py <label> <file>")
    label, path = argv[1], argv[2]
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    found = refused(text)
    for line, column, char in found:
        print(f"::error file={path},line={line},col={column}::{label} has {describe(char)}, "
              "which the stores refuse; write it in words")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
