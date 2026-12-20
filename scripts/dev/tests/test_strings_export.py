#!/usr/bin/env python3
"""Tests for scripts/dev/strings-export.py (stage C, step 4): run on fixture sources in a temporary repo.

Run: python3 scripts/dev/tests/test_strings_export.py
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest
import warnings

warnings.simplefilter("ignore", ResourceWarning)
SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "strings-export.py")
TABLE = "Resources/Languages/en.core.openorbital-recipe"
CONTEXT = "Languages/context/core.json"


def swift(body, name="Fixture.swift", target="OpenOrbitalSettingsUI"):
    return {f"Sources/{target}/{name}": "import SwiftUI\nstruct DeviceView: View {\n    var body: some View {\n"
            + body + "\n    }\n}\n"}


class Repo:
    def __init__(self, files):
        self._dir = tempfile.TemporaryDirectory()
        self.root = self._dir.name
        for path, text in files.items():
            self.write(path, text)

    def write(self, path, text):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as fh:
            fh.write(text)

    def read(self, path):
        with open(os.path.join(self.root, path), encoding="utf-8") as fh:
            return fh.read()

    def json(self, path):
        return json.loads(self.read(path))

    def run(self, *args):
        p = subprocess.run([sys.executable, SCRIPT, "--root", self.root, *args], capture_output=True, text=True)
        return p.returncode, p.stdout + p.stderr


def language_file(name, language, texts, translates="core"):
    return ("Resources/Languages/" + name, json.dumps({"kind": "language", "language": language, "translates": translates,
                                                        "texts": texts}))


class CoverageTests(unittest.TestCase):
    def repo(self, extra=()):
        files = dict(swift('        Text("x")'))
        files.update(dict([language_file("en.core.openorbital-recipe", "en", {"a.b": "A", "a.c": "C", "a.d": "D"})]))
        files.update(dict(extra))
        return Repo(files)

    def test_lists_the_keys_a_language_does_not_translate(self):
        r = self.repo([language_file("nl.core.openorbital-recipe", "nl", {"a.b": "A nl", "a.z": "Z"})])
        code, out = r.run("--coverage")
        self.assertEqual(code, 0, out)
        self.assertIn("nl.core.openorbital-recipe (nl): 2 key(s) not translated yet, 1 unknown to the English", out)
        self.assertIn("  a.c", out)
        self.assertIn("  a.d", out)
        self.assertIn("not in the English: a.z", out)
        self.assertNotIn("  a.b", out)

    def test_english_only_has_nothing_to_report(self):
        code, out = self.repo().run("--coverage")
        self.assertEqual(code, 0, out)
        self.assertIn("no language besides English ships yet", out)

    def test_a_recipe_file_is_held_against_its_context_list(self):
        r = self.repo([language_file("nl.openorbital.claude.openorbital-recipe", "nl", {"name": "N"}, "openorbital.claude")])
        r.write("Languages/context/openorbital.claude.json", json.dumps({"name": {}, "summary": {}}))
        code, out = r.run("--coverage")
        self.assertEqual(code, 0, out)
        self.assertIn("1 key(s) not translated yet", out)
        self.assertIn("  summary", out)


class ExportTests(unittest.TestCase):
    def test_normal_call_and_context(self):
        r = Repo(swift('        Button(tr("settings.demo.save", "Save {name}", ["name": n])) { store.save() }'))
        code, out = r.run()
        self.assertEqual(code, 0, out)
        table = r.json(TABLE)
        self.assertEqual(table["kind"], "language")
        self.assertEqual(table["translates"], "core")
        self.assertEqual(table["texts"], {"settings.demo.save": "Save {name}"})
        entry = r.json(CONTEXT)["settings.demo.save"]
        self.assertEqual(entry["element"], "swiftui.button")
        self.assertEqual(entry["placeholders"], {"name": ""})
        self.assertEqual(entry["function"], "unknown")
        self.assertIn("Fixture.swift", entry["source"])
        self.assertIn("DeviceView", entry["screen"])
        self.assertEqual(entry["buttonAction"], "store.save()")
        self.assertEqual(r.run("--check")[0], 0)

    def test_plural_is_an_object_and_order_is_stable(self):
        r = Repo(swift('        Text(trPlural("settings.demo.count", count: n, one: "{count} key", other: "{count} keys"))\n'
                       '        Text(tr("common.button.cancel", "Cancel"))'))
        self.assertEqual(r.run()[0], 0)
        texts = r.json(TABLE)["texts"]
        self.assertEqual(list(texts), ["common.button.cancel", "settings.demo.count"])
        self.assertEqual(texts["settings.demo.count"], {"one": "{count} key", "other": "{count} keys"})
        self.assertEqual(r.json(CONTEXT)["settings.demo.count"]["placeholders"], {"count": ""})

    def test_one_key_two_texts_names_both_places(self):
        files = swift('        Text(tr("common.button.ok", "OK"))')
        files.update(swift('        Text(tr("common.button.ok", "Okay"))', name="Other.swift"))
        code, out = Repo(files).run("--check")
        self.assertNotEqual(code, 0)
        self.assertIn("common.button.ok", out)
        self.assertIn("Fixture.swift:", out)
        self.assertIn("Other.swift:", out)

    def test_non_literal_key_or_english_names_file_and_line(self):
        r = Repo(swift('        Text(tr(someKey, "Hello"))\n        Text(tr("a.b.c", "Hi \\(name)"))\n'
                       '        Text(tr("a.b.d", base + "x"))'))
        code, out = r.run("--check")
        self.assertNotEqual(code, 0)
        self.assertIn("Fixture.swift:4", out)
        self.assertIn("Fixture.swift:5", out)
        self.assertIn("Fixture.swift:6", out)
        self.assertIn("cannot read", out)

    def test_bad_placeholder_and_bad_key(self):
        r = Repo(swift('        Text(tr("a.b.c", "Hi {Name}"))\n        Text(tr("Bad Key", "Hi"))\n'
                       '        Text(tr("single.word{", "Hi {"))'))
        code, out = r.run("--check")
        self.assertNotEqual(code, 0)
        self.assertIn("{Name}", out)
        self.assertIn("naming pattern", out)
        self.assertIn("single", out)

    def test_check_on_stale_table_prints_the_command(self):
        r = Repo(swift('        Text(tr("common.button.ok", "OK"))'))
        self.assertEqual(r.run()[0], 0)
        self.assertEqual(r.run("--check")[0], 0)
        r.write("Sources/OpenOrbitalSettingsUI/Fixture.swift",
                r.read("Sources/OpenOrbitalSettingsUI/Fixture.swift").replace('"OK"', '"Okay"'))
        code, out = r.run("--check")
        self.assertNotEqual(code, 0)
        self.assertIn("scripts/dev/strings-export.py", out)
        self.assertIn("differs", out)
        self.assertEqual(r.run()[0], 0)
        self.assertEqual(r.run("--check")[0], 0)

    def test_context_entries_are_preserved_and_pruned_only_on_request(self):
        r = Repo(swift('        Text(tr("common.button.ok", "OK {who}"))'))
        self.assertEqual(r.run()[0], 0)
        ctx = r.json(CONTEXT)
        ctx["common.button.ok"]["function"] = "Confirms the dialog."
        ctx["common.button.ok"]["placeholders"]["who"] = "the user's name"
        ctx["common.button.ok"]["keepTerms"] = ["OK"]
        ctx["common.button.ok"]["translatorNote"] = "extra field"
        ctx["gone.key.here"] = {"function": "old"}
        r.write(CONTEXT, json.dumps(ctx))
        self.assertEqual(r.run()[0], 0)
        kept = r.json(CONTEXT)
        self.assertEqual(kept["common.button.ok"]["function"], "Confirms the dialog.")
        self.assertEqual(kept["common.button.ok"]["placeholders"], {"who": "the user's name"})
        self.assertEqual(kept["common.button.ok"]["keepTerms"], ["OK"])
        self.assertEqual(kept["common.button.ok"]["translatorNote"], "extra field")
        self.assertIn("gone.key.here", kept)
        self.assertEqual(r.run("--check")[0], 0)   # a stale entry is a note, not a failure
        self.assertEqual(r.run("--prune")[0], 0)
        pruned = r.json(CONTEXT)
        self.assertNotIn("gone.key.here", pruned)
        self.assertEqual(pruned["common.button.ok"]["function"], "Confirms the dialog.")

    def test_missing_context_entry_fails_check(self):
        r = Repo(swift('        Text(tr("common.button.ok", "OK"))'))
        self.assertEqual(r.run()[0], 0)
        r.write(CONTEXT, "{}")
        code, out = r.run("--check")
        self.assertNotEqual(code, 0)
        self.assertIn("no entry", out)

    def test_stage_b_table_and_pending_fold_into_the_table(self):
        files = swift('        Text(tr("common.button.ok", "OK"))')
        files["docs/STAGE-B-KEYS.md"] = ("| Key | English | Dutch | Element | Function | Frames |\n|---|---|---|---|---|---|\n"
                                         "| `action.media.mute` | Mute | Geluid uit | action name | Media key name. | — |\n"
                                         "\n## Data layers (never translated)\n| `data.x.y` | Nope | | | | |\n")
        files["scripts/dev/stage-b-keys-pending.json"] = json.dumps({"_comment": "x", "review.demo.title": "Review {name}"})
        r = Repo(files)
        self.assertEqual(r.run()[0], 0)
        texts = r.json(TABLE)["texts"]
        self.assertEqual(texts, {"action.media.mute": "Mute", "common.button.ok": "OK",
                                 "review.demo.title": "Review {name}"})
        ctx = r.json(CONTEXT)
        self.assertEqual(ctx["action.media.mute"]["element"], "action name")
        self.assertEqual(ctx["action.media.mute"]["function"], "Media key name.")

    def test_lookup_definitions_are_not_calls(self):
        files = {"Sources/OpenOrbitalCore/Strings.swift": 'public func tr(_ key: String, _ english: String) -> String { english }\n'}
        r = Repo(files)
        self.assertEqual(r.run()[0], 0)
        self.assertEqual(r.json(TABLE)["texts"], {})


if __name__ == "__main__":
    unittest.main()
