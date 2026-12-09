#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
Checks the files of this repository that are built into Ethos, so that a mistake in a translation
is caught by the pull request instead of breaking the firmware build or the radio.

translations/ethos/*.csv (the radio UI):
  - valid UTF-8 and CSV, at least 3 columns on each line, keys made of letters, digits and _
  - no duplicate key with different values (only the last one is used)
  - no key missing compared to en.csv (the firmware build fails on a missing key)
  - TRANSLATION_KEY equal to the file name, TRANSLATION_DIRECTION equal to L2R or R2L
  - each value encoded on 254 bytes at most (the firmware build fails above)
  - same printf formats (%d, %s, %.1f...) as en.csv, in the same order (a wrong format can crash the radio)
  - only the {CONSTANTS} known by the firmware build
  - only characters available in the Ethos fonts
  - SPECIAL_CHARS: at most --special-chars-max characters, no duplicate, no space

help/**/*.md: only characters available in the Ethos fonts
translations/suite/*.json: valid JSON

Errors make the check fail, warnings are only displayed.
With --baseline, only the errors which are not already in the baseline make the check fail: the errors already present
before the change are displayed as warnings.

The rules mirror the Ethos build tools (encode_translation.py, charset.py, font.py) and the keyboard: keep them in sync.
"""

import argparse
import csv
import io
import json
import os
import re
import sys

REFERENCE_LANGUAGE = "en"

# Columns of the CSV files: key, context, then one value per radios family (an empty value means the previous column)
FIRST_VALUE_COLUMN = 2
VALUE_COLUMNS = {
    2: "X20 / XE / V20",
    3: "X18RS / X18R / TWXLITERII / VX10 / X14 / T14 / V15",
    4: "other radios",
}

# Each value is stored with its length on 1 byte, including the trailing 0
MAX_ENCODED_LENGTH = 254

# The numbers keyboard has 19 keys for the special chars
SPECIAL_CHARS_MAX = 19

CONSTANTS = ("HARDWARE_FUNCTION_SWITCHES", "HARDWARE_FUNCTION_SWITCHES_PER_SIDE", "DISP_LABEL")

TRANSLATION_DIRECTIONS = ("L2R", "R2L")

# Keys allowed in a translation without being in en.csv
EXTRA_KEYS = ("TRANSLATION_DIRECTION",)
EXTRA_KEYS_PREFIXES = ("EDITABLE_",)  # text proposed when editing the string xxx (falls back to xxx)

KEY_REGEX = re.compile(r"^[A-Za-z0-9_]+$")
# No space flag and no j/t length modifier: "100% to" or "50% je" are text, not formats
FORMAT_REGEX = re.compile(r"%[-+0#]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|z)?[diouxXfFeEgGcsp]")
CONSTANT_REGEX = re.compile(r"\{([A-Za-z0-9_]*)\}")

# Unicode ranges included in the Ethos fonts (see charset.py in Ethos)
FONT_RANGES = (
    (0x0020, 0x007E),  # ASCII
    (0x0080, 0x02FF),  # Latin
    (0x0370, 0x03FF),  # Greek
    (0x0400, 0x04FF),  # Cyrillic
    (0x0590, 0x05FF),  # Hebrew
    (0x0E00, 0x0E7F),  # Thai
    (0x10A0, 0x10FF),  # Georgian
    (0x1C90, 0x1CBF),  # Georgian extended
    (0x2190, 0x22FF),  # Arrows, mathematical operators
    (0x2500, 0x257F),  # Box drawing
    (0x2D00, 0x2D2F),  # Georgian supplement
    (0x2E00, 0x2E7F),  # Supplemental punctuation (Hebrew)
    (0x3044, 0x9FFF),  # CJK
)


class Report:
    def __init__(self, root):
        self.root = root
        self.messages = []  # (level, path, line, message)

    def relative(self, path):
        return os.path.relpath(path, self.root).replace("\\", "/")

    def add(self, level, path, line, message):
        self.messages.append((level, self.relative(path), line, message))

    def error(self, path, line, message):
        self.add("error", path, line, message)

    def warning(self, path, line, message):
        self.add("warning", path, line, message)

    def errors_keys(self):
        # Line numbers are not part of the key: they change when lines are added above
        return {(path, message) for level, path, line, message in self.messages if level == "error"}


def output(level, path, line, message):
    location = "%s%s" % (path, ":%d" % line if line else "")
    if os.environ.get("GITHUB_ACTIONS"):
        # GitHub annotations, displayed on the lines of the pull request. The location is repeated in the message:
        # the log only displays the message, and GitHub only keeps the first 10 annotations of each level
        text = "::%s file=%s%s,title=%s::%s: %s" % (level, path, ",line=%d" % line if line else "", location, location, message)
    else:
        text = "%s: %s: %s" % (location, level, message)
    sys.stdout.buffer.write((text + "\n").encode("utf-8"))


def is_char_in_fonts(c):
    code = ord(c)
    return c == "\n" or any(first <= code <= last for first, last in FONT_RANGES)


def check_chars(report, path, line, text):
    for c in sorted(set(text)):
        if not is_char_in_fonts(c):
            report.error(path, line, "character %r (U+%04X) not available in the Ethos fonts" % (c, ord(c)))


def read_text(report, path):
    with open(path, "rb") as f:
        data = f.read()
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as e:
        report.error(path, None, "not a valid UTF-8 file (%s)" % e)
        return None
    if text.startswith("﻿"):
        report.warning(path, None, "the file starts with a BOM")
        text = text[1:]
    return text


class TranslationFile:
    def __init__(self, path):
        self.path = path
        self.language = os.path.splitext(os.path.basename(path))[0]
        self.values = {}  # key -> {column: value}
        self.lines = {}  # key -> line number

    @staticmethod
    def resolve(values, column):
        # Same as encode_translation.py: an empty value means the previous column
        while column > FIRST_VALUE_COLUMN and not values.get(column):
            column -= 1
        return values.get(column, "")

    def value(self, key, column):
        values = self.values.get(key)
        return None if values is None else self.resolve(values, column)

    def distinct_values(self, key):
        # The values of the radios families, grouped when identical (each problem is reported once):
        # list of (label for the messages, value, columns)
        groups = {}
        for column in VALUE_COLUMNS:
            groups.setdefault(self.value(key, column), []).append(column)
        if len(groups) == 1:
            return [("", value, columns) for value, columns in groups.items()]
        return [(" (%s)" % ", ".join(VALUE_COLUMNS[column] for column in columns), value, columns) for value, columns in groups.items()]

    def read(self, report):
        text = read_text(report, self.path)
        if text is None:
            return False
        try:
            reader = csv.reader(io.StringIO(text, newline=""))
            next(reader, None)  # header
            for line in reader:
                if not line or (len(line) == 1 and not line[0].strip()):
                    continue
                key = line[0]
                if not KEY_REGEX.match(key):
                    report.error(self.path, reader.line_num, "invalid key %r (only letters, digits and _ allowed)" % key)
                    continue
                if len(line) <= FIRST_VALUE_COLUMN:
                    report.error(self.path, reader.line_num, "key %s: %d column(s), the value is missing (expected: key,context,\"value\")" % (key, len(line)))
                    continue
                values = {column: line[column].replace("\\n", "\n") for column in VALUE_COLUMNS if column < len(line)}
                if key in self.values:
                    # Same as encode_translation.py: the last definition is used
                    if all(self.resolve(values, column) == self.resolve(self.values[key], column) for column in VALUE_COLUMNS):
                        report.warning(self.path, reader.line_num, "key %s already defined line %d with the same value" % (key, self.lines[key]))
                    else:
                        report.error(self.path, reader.line_num, "key %s already defined line %d with another value: only this one is used" % (key, self.lines[key]))
                self.lines[key] = reader.line_num
                self.values[key] = values
        except csv.Error as e:
            report.error(self.path, None, "invalid CSV: %s" % e)
            return False
        return True


def check_translation(report, translation, reference, special_chars_max):
    path = translation.path
    is_reference = translation is reference

    for key in reference.values:
        if key not in translation.values:
            report.error(path, None, "key %s missing (defined in %s.csv line %d)" % (key, REFERENCE_LANGUAGE, reference.lines[key]))

    for key in translation.values:
        line = translation.lines[key]

        if not is_reference and key not in reference.values and key not in EXTRA_KEYS and not key.startswith(EXTRA_KEYS_PREFIXES):
            report.warning(path, line, "key %s not in %s.csv: it is not used" % (key, REFERENCE_LANGUAGE))

        for radios, value, columns in translation.distinct_values(key):
            check_chars(report, path, line, value)

            length = len(value.encode("utf-8"))
            if length > MAX_ENCODED_LENGTH:
                report.error(path, line, "key %s%s: %d bytes, maximum %d" % (key, radios, length, MAX_ENCODED_LENGTH))

            for constant in CONSTANT_REGEX.findall(value):
                if constant not in CONSTANTS:
                    report.error(path, line, "key %s%s: unknown constant {%s}, allowed: %s" % (key, radios, constant, ", ".join("{%s}" % c for c in CONSTANTS)))

            if not is_reference and key in reference.values and key != "SPECIAL_CHARS":
                found = FORMAT_REGEX.findall(value)
                for column in columns:
                    expected = FORMAT_REGEX.findall(reference.value(key, column))
                    if found != expected:
                        if not found:
                            # No crash, but the value is not displayed
                            report.warning(path, line, "key %s%s: no format, %s expected as in %s.csv" % (key, radios, " ".join(expected), REFERENCE_LANGUAGE))
                        else:
                            report.error(path, line, "key %s%s: formats %s, %s expected as in %s.csv (same formats in the same order)" % (key, radios, " ".join(found), " ".join(expected) or "none", REFERENCE_LANGUAGE))
                        break

    translation_key = translation.value("TRANSLATION_KEY", FIRST_VALUE_COLUMN)
    if translation_key is not None and translation_key != translation.language:
        report.error(path, translation.lines["TRANSLATION_KEY"], "TRANSLATION_KEY is %r, %r expected (the file name)" % (translation_key, translation.language))

    direction = translation.value("TRANSLATION_DIRECTION", FIRST_VALUE_COLUMN)
    if direction is not None and direction not in TRANSLATION_DIRECTIONS:
        report.error(path, translation.lines["TRANSLATION_DIRECTION"], "TRANSLATION_DIRECTION is %r, one of %s expected" % (direction, ", ".join(TRANSLATION_DIRECTIONS)))

    if "SPECIAL_CHARS" in translation.values:
        line = translation.lines["SPECIAL_CHARS"]
        for radios, special_chars, _ in translation.distinct_values("SPECIAL_CHARS"):
            if len(special_chars) > special_chars_max:
                report.error(path, line, "SPECIAL_CHARS%s: %d characters, maximum %d" % (radios, len(special_chars), special_chars_max))
            duplicates = sorted(set(c for c in special_chars if special_chars.count(c) > 1))
            if duplicates:
                report.error(path, line, "SPECIAL_CHARS%s: duplicate characters %s" % (radios, " ".join(duplicates)))
            if any(c.isspace() for c in special_chars):
                report.error(path, line, "SPECIAL_CHARS%s: spaces are not allowed" % radios)


def check_translations(report, root, special_chars_max):
    translations_path = os.path.join(root, "translations", "ethos")
    if not os.path.isdir(translations_path):
        return
    translations = {}
    for filename in sorted(os.listdir(translations_path)):
        if filename.endswith(".csv"):
            translation = TranslationFile(os.path.join(translations_path, filename))
            if translation.read(report):
                translations[translation.language] = translation

    reference = translations.get(REFERENCE_LANGUAGE)
    if reference is None:
        report.error(translations_path, None, "%s.csv missing or unreadable, the translations can't be checked" % REFERENCE_LANGUAGE)
        return

    for translation in translations.values():
        check_translation(report, translation, reference, special_chars_max)


def check_help(report, root):
    for directory, _, files in os.walk(os.path.join(root, "help")):
        for filename in sorted(files):
            if filename.endswith(".md"):
                path = os.path.join(directory, filename)
                text = read_text(report, path)
                if text is not None:
                    for number, line in enumerate(text.splitlines(), 1):
                        check_chars(report, path, number, line)


def check_suite(report, root):
    suite_path = os.path.join(root, "translations", "suite")
    if not os.path.isdir(suite_path):
        return
    for filename in sorted(os.listdir(suite_path)):
        if filename.endswith(".json"):
            path = os.path.join(suite_path, filename)
            text = read_text(report, path)
            if text is not None:
                try:
                    json.loads(text)
                except json.JSONDecodeError as e:
                    report.error(path, e.lineno, "invalid JSON: %s" % e.msg)


def check(root, special_chars_max):
    report = Report(root)
    check_translations(report, root, special_chars_max)
    check_help(report, root)
    check_suite(report, root)
    return report


def main():
    parser = argparse.ArgumentParser(description="Checks the Ethos translations")
    parser.add_argument("--root", default=os.path.join(os.path.dirname(os.path.realpath(__file__)), "../.."), help="Repository to check")
    parser.add_argument("--baseline", help="Same repository before the change: its errors are only displayed as warnings")
    parser.add_argument("--special-chars-max", type=int, default=SPECIAL_CHARS_MAX, help="Maximum length of SPECIAL_CHARS")
    args = parser.parse_args()

    report = check(os.path.abspath(args.root), args.special_chars_max)
    baseline_errors = check(os.path.abspath(args.baseline), args.special_chars_max).errors_keys() if args.baseline else set()

    errors = warnings = existing = 0
    for level, path, line, message in report.messages:
        if level == "error" and (path, message) in baseline_errors:
            level = "warning"
            message = "%s (already present before this change)" % message
            existing += 1
        if level == "error":
            errors += 1
        else:
            warnings += 1
        output(level, path, line, message)

    summary = "%d error(s), %d warning(s)" % (errors, warnings)
    if args.baseline:
        summary += ", including %d error(s) already present before this change" % existing
    print(summary)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
