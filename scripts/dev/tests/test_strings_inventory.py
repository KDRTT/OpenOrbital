#!/usr/bin/env python3
"""Tests for scripts/dev/strings-inventory.py (the stage-C gate): run on fixture sources in a temporary repo.

Run: python3 scripts/dev/tests/test_strings_inventory.py
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "strings-inventory.py")
FILE = "Sources/OpenOrbitalSettingsUI/Fixture.swift"


def swift(body):
    return "import SwiftUI\nstruct V: View {\n    var body: some View {\n" + body + "\n    }\n}\n"


class Repo:
    def __init__(self, source):
        self.dir = tempfile.TemporaryDirectory()
        self._keep = self.dir
        self.root = self.dir.name
        self.write(source)
        self.allow = os.path.join(self.root, "Languages", "not-converted.json")
        self.logic = os.path.join(self.root, "Languages", "logic-on-text.json")

    def write(self, source):
        path = os.path.join(self.root, FILE)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(source)

    def put(self, path, rows):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(rows, fh)

    def run(self, *args):
        p = subprocess.run([sys.executable, SCRIPT, "--root", self.root, *args], capture_output=True, text=True)
        return p.returncode, p.stdout, p.stderr

    def gate(self, *extra):
        return self.run("--fail-on-visible", "--allow", self.allow, *extra)

    def read(self, path):
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)


def row(text, count=1, file=FILE, reason="identifier"):
    r = {"file": file, "text": text, "count": count}
    if reason:
        r["reason"] = reason
    return r


class VisibleGate(unittest.TestCase):
    def test_new_literal_fails_and_names_file_text_and_fix(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [])
        code, _, err = r.gate()
        self.assertEqual(code, 1)
        self.assertIn("Fixture.swift", err)
        self.assertIn("Open the door", err)
        self.assertIn("wrap it in tr(", err)

    def test_allowed_literal_passes(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [row("Open the door")])
        self.assertEqual(r.gate()[0], 0)

    def test_allow_survives_a_moved_line(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [row("Open the door")])
        r.write(swift('        Spacer()\n        Spacer()\n        Text("Open the door")'))
        self.assertEqual(r.gate()[0], 0)

    def test_tr_call_passes(self):
        r = Repo(swift('        Text(tr("apps.title", "Open the door"))'))
        r.put(r.allow, [])
        self.assertEqual(r.gate()[0], 0)

    def test_tr_plural_and_stage_b_text_pass(self):
        r = Repo(swift('        Text(trPlural("apps.count", 2, "%d doors"))\n        Text(StageBText.text("a.b"))'))
        r.put(r.allow, [])
        self.assertEqual(r.gate()[0], 0)

    def test_second_copy_of_an_allowed_text_fails(self):
        r = Repo(swift('        Text("Open the door")\n        Text("Open the door")'))
        r.put(r.allow, [row("Open the door", 1)])
        code, _, err = r.gate()
        self.assertEqual(code, 1)
        self.assertIn("Open the door", err)

    def test_stale_entry_fails(self):
        r = Repo(swift('        Text(tr("apps.title", "Open the door"))'))
        r.put(r.allow, [row("Open the door")])
        code, _, err = r.gate()
        self.assertEqual(code, 1)
        self.assertIn("stale entry", err)

    def test_lowered_count_is_stale(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [row("Open the door", 2)])
        self.assertEqual(r.gate()[0], 1)

    def test_identifiers_and_logs_are_not_visible(self):
        r = Repo(swift('        Image(systemName: "gear")\n        let _ = print("Open the door")'))
        r.put(r.allow, [])
        self.assertEqual(r.gate()[0], 0)


class UpdateAllow(unittest.TestCase):
    def test_removes_stale_and_lowers_counts(self):
        r = Repo(swift('        Text("Kept text")'))
        r.put(r.allow, [row("Kept text", 3), row("Gone text")])
        code, out, _ = r.run("--update-allow", "--allow", r.allow)
        self.assertEqual(code, 0)
        self.assertEqual(r.read(r.allow), [row("Kept text", 1)])
        self.assertEqual(r.gate()[0], 0)

    def test_never_adds(self):
        r = Repo(swift('        Text("Brand new text")'))
        r.put(r.allow, [row("Gone text")])
        code, _, err = r.run("--update-allow", "--allow", r.allow)
        self.assertEqual(code, 1)
        self.assertIn("Brand new text", err)
        self.assertEqual(r.read(r.allow), [])
        self.assertEqual(r.gate()[0], 1)

    def test_never_raises_a_count(self):
        r = Repo(swift('        Text("Same text")\n        Text("Same text")'))
        r.put(r.allow, [row("Same text", 1)])
        r.run("--update-allow", "--allow", r.allow)
        self.assertEqual(r.read(r.allow), [row("Same text", 1)])

    def test_init_creates_but_never_overwrites(self):
        r = Repo(swift('        Text("Open the door")'))
        self.assertEqual(r.run("--init-allow", "--allow", r.allow)[0], 0)
        self.assertEqual(r.read(r.allow), [row("Open the door", reason=None)])
        self.assertEqual(r.run("--init-allow", "--allow", r.allow)[0], 2)


class Reasons(unittest.TestCase):
    def test_entry_without_a_reason_fails_and_names_the_choices(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [row("Open the door", reason=None)])
        code, _, err = r.gate()
        self.assertEqual(code, 1)
        self.assertIn("no reason", err)
        self.assertIn("Open the door", err)
        self.assertIn("developerOnly", err)

    def test_entry_with_an_unknown_reason_fails(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [row("Open the door", reason="because")])
        code, _, err = r.gate()
        self.assertEqual(code, 1)
        self.assertIn("unknown reason", err)

    def test_every_listed_reason_is_accepted(self):
        for reason in ["identifier", "fileName", "otherProductLabel", "productName", "technical", "developerOnly",
                       "storedName"]:
            r = Repo(swift('        Text("Open the door")'))
            r.put(r.allow, [row("Open the door", reason=reason)])
            self.assertEqual(r.gate()[0], 0, reason)

    def test_update_keeps_reasons(self):
        r = Repo(swift('        Text("Kept text")'))
        r.put(r.allow, [row("Kept text", 3, reason="productName"), row("Gone text", reason="technical")])
        self.assertEqual(r.run("--update-allow", "--allow", r.allow)[0], 0)
        self.assertEqual(r.read(r.allow), [row("Kept text", 1, reason="productName")])

    def test_update_refuses_a_list_with_a_missing_reason(self):
        r = Repo(swift('        Text("Kept text")'))
        r.put(r.allow, [row("Kept text", reason=None)])
        code, _, err = r.run("--update-allow", "--allow", r.allow)
        self.assertEqual(code, 1)
        self.assertIn("no reason", err)

    def test_logic_list_needs_no_reason(self):
        r = Repo(swift('        Text("Open the door")'))
        r.put(r.allow, [row("Open the door")])
        r.put(r.logic, [])
        self.assertEqual(r.run("--fail-on-visible", "--allow", r.allow, "--fail-on-logic-text", "--logic-allow", r.logic)[0], 0)


class CoreFieldArguments(unittest.TestCase):
    """Field names, codes and path suffixes in Core code are never shown text, so they need no allow entry."""
    CORE = "Sources/OpenOrbitalCore/Fixture.swift"

    def core(self, body):
        r = Repo("")
        path = os.path.join(r.root, self.CORE)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("enum E {\n    static func f() throws {\n" + body + "\n    }\n}\n")
        os.remove(os.path.join(r.root, FILE))
        r.put(r.allow, [])
        return r

    def test_field_arguments_and_codes_are_skipped(self):
        r = self.core('        throw RecipeError.badValue("version", v)\n        _ = try top.string("device")\n'
                      '        throw Problem(code: "not-json", sentence: s)\n        throw X.idMismatch(path + ".id", inside: i)\n'
                      '        throw RecipeError.duplicate(n, at: "builtBlocks")')
        self.assertEqual(r.gate()[0], 0, r.gate()[2])

    def test_a_sentence_in_the_same_call_still_fails(self):
        r = self.core('        throw RecipeError.badValue("version", "This is a shown sentence")')
        code, _, err = r.gate()
        self.assertEqual(code, 1)
        self.assertIn("This is a shown sentence", err)

    def test_the_rule_is_for_core_only(self):
        r = Repo(swift('        Text(verbatim: "Hello world")\n        Menu.string("Device")'))
        r.put(r.allow, [])
        self.assertEqual(r.gate()[0], 1)


class LogicOnText(unittest.TestCase):
    def logic(self, r):
        return r.run("--fail-on-logic-text", "--logic-allow", r.logic)

    def test_prefix_test_on_a_title_fails(self):
        r = Repo(swift('        if summary(app).hasPrefix("New") { }'))
        r.put(r.logic, [])
        code, _, err = self.logic(r)
        self.assertEqual(code, 1)
        self.assertIn('hasPrefix("New")', err)

    def test_known_entry_passes_and_stale_fails(self):
        src = '        if summary(app).hasPrefix("New") { }'
        r = Repo(swift(src))
        r.put(r.logic, [row(src.strip())])
        self.assertEqual(self.logic(r)[0], 0)
        r.write(swift("        Spacer()"))
        code, _, err = self.logic(r)
        self.assertEqual(code, 1)
        self.assertIn("stale entry", err)

    def test_comparison_on_an_id_is_fine(self):
        r = Repo(swift('        if kind == "action" || key.hasPrefix("music.") { }'))
        r.put(r.logic, [])
        self.assertEqual(self.logic(r)[0], 0)

    def test_comparison_with_a_shown_text_fails(self):
        r = Repo(swift('        Text("Add Application")\n        if choice == "Add Application" { }'))
        r.put(r.logic, [])
        self.assertEqual(self.logic(r)[0], 1)

    def test_update_never_adds_logic_entries(self):
        r = Repo(swift('        if summary(app).hasPrefix("New") { }'))
        r.put(r.logic, [])
        code, _, _ = r.run("--update-allow", "--logic-allow", r.logic)
        self.assertEqual(code, 1)
        self.assertEqual(r.read(r.logic), [])


if __name__ == "__main__":
    import warnings
    warnings.simplefilter("ignore")
    unittest.main(verbosity=1)
