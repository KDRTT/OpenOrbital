#!/usr/bin/env python3
"""Writes the English text table and the translators' context file from the code (stage C, step 4). Developer only.

    scripts/dev/strings-export.py            write both files (the one regeneration command)
    scripts/dev/strings-export.py --check    fail when a committed file is stale or a call cannot be read (scripts/test.sh)
    scripts/dev/strings-export.py --prune    also drop context entries whose key no longer exists
    scripts/dev/strings-export.py --coverage report, per shipped language file, the keys it does not translate yet
                                             (a report, never a failure; exit 0)

Reads every `tr("key", "English", values)` and `trPlural("key", count:, one:, other:, values)` call under Sources/, the
stage B table (docs/STAGE-B-KEYS.md) and its pending keys (scripts/dev/stage-b-keys-pending.json), and writes
  Resources/Languages/en.core.openorbital-recipe   a recipe of kind `language` (docs/history/DESIGN-languages.md, section 3)
  Languages/context/core.json                      per key what the script can know; people fill in the rest
Keys are written in sorted order so a diff shows only what changed. A field of the context file that a person filled in
is never overwritten; an entry is dropped only with --prune.
"""
import argparse
import importlib.util
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REGENERATE = "scripts/dev/strings-export.py"

TABLE_PATH = os.path.join("Resources", "Languages", "en.core.openorbital-recipe")
CONTEXT_PATH = os.path.join("Languages", "context", "core.json")
STAGE_B_TABLE = os.path.join("docs", "STAGE-B-KEYS.md")
STAGE_B_PENDING = os.path.join("scripts", "dev", "stage-b-keys-pending.json")
STAGE_B_PLURALS = os.path.join("scripts", "dev", "stage-b-plurals.json")

# Files that hold the lookup itself or forward a key they were given: their calls are not texts.
SKIP_FILES = {"Strings.swift", "StageBText.swift"}

KEY_RE = re.compile(r"^[a-z][A-Za-z0-9]*(\.[A-Za-z0-9-]+){1,7}$")
KEY_MAX = 120
PLACEHOLDER_RE = re.compile(r"^[a-z][A-Za-z0-9]{0,23}$")
TOKEN_RE = re.compile(r"\{\{|\}\}|\{([^{}]*)\}|[{}]")
CALL_RE = re.compile(r"(?<![\w.])(tr|trPlural)\s*\(")
TEXT_MAX = 1000
UNKNOWN = "unknown"

HEADER = {
    "format": "openorbital.recipe",
    "kind": "language",
    "formatVersion": 1,
    "id": "lang.en.core",
    "name": "Open Orbital in English",
    "version": "1",
    "author": "Open Orbital",
    "license": "MIT",
    "language": "en",
    "languageName": "English",
    "translates": "core",
    "plural": "one-other",
}


def load_inventory():
    spec = importlib.util.spec_from_file_location("strings_inventory", os.path.join(HERE, "strings-inventory.py"))
    mod = importlib.util.module_from_spec(spec)
    sys.modules["strings_inventory"] = mod
    spec.loader.exec_module(mod)
    return mod


# ---- reading the calls ----

ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}


def decode(raw):
    """The text of a plain single-line Swift string literal (with its quotes), or None when it is not one."""
    if not (len(raw) >= 2 and raw.startswith('"') and raw.endswith('"')) or raw.startswith('"""'):
        return None
    body, out, i = raw[1:-1], [], 0
    while i < len(body):
        c = body[i]
        if c == "\\":
            i += 1
            if i >= len(body):
                return None
            n = body[i]
            if n in ESCAPES:
                out.append(ESCAPES[n])
            elif n == "u" and body[i + 1:i + 2] == "{":
                j = body.find("}", i)
                if j < 0:
                    return None
                out.append(chr(int(body[i + 2:j], 16)))
                i = j
            else:
                return None   # "\(" interpolation or an escape we do not know
        else:
            out.append(c)
        i += 1
    return "".join(out)


def split_args(src, code, a, b):
    """Top-level argument spans (start, end) between a and b in the blanked source."""
    spans, depth, start = [], 0, a
    for i in range(a, b):
        c = code[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            spans.append((start, i))
            start = i + 1
    if src[start:b].strip():
        spans.append((start, b))
    return spans


def find_close(code, open_pos):
    depth = 0
    for i in range(open_pos, len(code)):
        if code[i] == "(":
            depth += 1
        elif code[i] == ")":
            depth -= 1
            if depth == 0:
                return i
    return -1


class Call:
    def __init__(self, fn, file, line, key, english, member, view, kind, button):
        self.fn, self.file, self.line, self.key, self.english = fn, file, line, key, english
        self.member, self.view, self.kind, self.button = member, view, kind, button

    @property
    def place(self):
        return f"{self.file}:{self.line}"


def read_calls(root, inv, errors):
    calls = []
    for dirpath, _, files in os.walk(os.path.join(root, "Sources")):
        for f in sorted(files):
            if not f.endswith(".swift") or f in SKIP_FILES:
                continue
            path = os.path.join(dirpath, f)
            rel = os.path.relpath(path, root)
            src = open(path, encoding="utf-8").read()
            lits, code = inv.lex(src)
            by_start = {l.start: l for l in lits if l.nested_in is None}
            events = inv.build_stack_index(code)
            target = inv.target_of(path, root)
            for m in CALL_RE.finditer(code):
                if re.search(r"\bfunc\s+$", code[max(0, m.start() - 12):m.start()]):
                    continue
                open_pos = m.end() - 1
                close = find_close(code, open_pos)
                line = inv.line_of(src, m.start())
                where = f"{rel}:{line}"
                if close < 0:
                    errors.append(f"{where}: the call {m.group(1)}( is not closed; the script cannot read it")
                    continue
                call = read_call(m.group(1), src, code, by_start, split_args(src, code, open_pos + 1, close), where, errors)
                if call is None:
                    continue
                keyt, english = call
                info = context_of(inv, rel, target, src, code, events, m.start(), close + 1, english)
                calls.append(Call(m.group(1), rel, line, keyt, english, info["member"], info["view"], info["kind"],
                                  info.get("buttonAction")))
    return calls


def literal(src, code, by_start, span):
    """(text, None) for a plain string literal argument, (None, why) otherwise."""
    a, b = span
    raw = src[a:b]
    lead = len(raw) - len(raw.lstrip())
    stripped = raw.strip()
    lit = by_start.get(a + lead)
    if lit is None or lit.end != a + lead + len(stripped):
        return None, "is not a string literal"
    text = decode(stripped)
    if text is None:
        return None, "is a string with interpolation or an escape the script cannot read"
    return text, None


def read_call(fn, src, code, by_start, spans, where, errors):
    """(key, english) of one call: english is a text, or {"one", "other"} for trPlural. None when unreadable."""
    names = ["key", "English"] if fn == "tr" else ["key", "count", "one", "other"]
    labels = [None, None] if fn == "tr" else [None, "count", "one", "other"]
    if len(spans) < len(names):
        errors.append(f"{where}: {fn}(…) needs {', '.join(names)}; the script cannot read it")
        return None
    got, ok = {}, True
    for name, want, span in zip(names, labels, spans):
        m = re.match(r"\s*([A-Za-z_]\w*)\s*:", code[span[0]:span[1]])
        label = m.group(1) if m else None
        if label != want:
            errors.append(f"{where}: argument {name} of {fn}(…) should be "
                          f"{'unlabelled' if want is None else want + ':'}; the script cannot read it")
            return None
        if name == "count":
            continue
        text, why = literal(src, code, by_start, (span[0] + (m.end() if m else 0), span[1]))
        if text is None:
            errors.append(f"{where}: the {name} of {fn}(…) {why}; the script cannot read it")
            ok = False
        else:
            got[name] = text
    if not ok:
        return None
    if fn == "tr":
        return got["key"], got["English"]
    return got["key"], {"one": got["one"], "other": got["other"]}


def context_of(inv, rel, target, src, code, events, start, end, english):
    """The enclosing view, member and element kind of a call, from the inventory's classifier."""
    text = english if isinstance(english, str) else english["other"]
    lit = inv.Lit(start, end, '"' + text + '"')
    try:
        info = inv.classify(rel, target, src, code, events, lit, None)
    except Exception:   # a heuristic: never let it stop the export
        info = {}
    kind = info.get("kind")
    if not kind:
        call = info.get("call", "none")
        base = os.path.basename(rel)
        if base in inv.DEVICE_FILES:
            kind = "device.drawn"
        elif base in inv.ERROR_FILES:
            kind = "error"
        elif call in inv.SWIFTUI:
            kind = inv.SWIFTUI[call]
        elif call in inv.APPKIT:
            kind = inv.APPKIT[call]
        else:
            kind = UNKNOWN
    return {"member": info.get("member", UNKNOWN), "view": info.get("view", UNKNOWN), "kind": kind,
            "buttonAction": info.get("buttonAction")}


# ---- the stage B table ----

def read_stage_b(root):
    """[(key, english, element, function, source)] from the designer's table and the pending keys."""
    rows = []
    table = os.path.join(root, STAGE_B_TABLE)
    if os.path.exists(table):
        for line in open(table, encoding="utf-8").read().split("\n"):
            if line.startswith("## Data layers"):
                break
            if not line.startswith("| `"):
                continue
            cells = line.split(" | ")
            if len(cells) < 5:
                continue
            rows.append((cells[0][2:].strip("` "), cells[1], cells[3], cells[4], STAGE_B_TABLE))
    pending = os.path.join(root, STAGE_B_PENDING)
    if os.path.exists(pending):
        for k, v in json.load(open(pending, encoding="utf-8")).items():
            if not k.startswith("_"):
                rows.append((k, v, UNKNOWN, UNKNOWN, STAGE_B_PENDING))
    plurals = os.path.join(root, STAGE_B_PLURALS)
    if os.path.exists(plurals):     # a text with a count: its other form is in the table, its singular here
        one = json.load(open(plurals, encoding="utf-8"))
        rows = [(k, {"one": one[k], "other": v} if k in one else v, *rest) for k, v, *rest in rows]
    return rows


# ---- the model ----

def placeholders_of(text, errors, where):
    """Names in `{name}` order of appearance; reports unmatched braces and names that break the rule."""
    names = []
    for m in TOKEN_RE.finditer(text):
        tok = m.group(0)
        if tok in ("{{", "}}"):
            continue
        if m.group(1) is None:
            errors.append(f"{where}: a single {tok!r} in the English text {text!r} (write {tok}{tok} for a brace)")
            continue
        if not PLACEHOLDER_RE.match(m.group(1)):
            errors.append(f"{where}: the placeholder {{{m.group(1)}}} breaks the name rule "
                          f"{PLACEHOLDER_RE.pattern} (in {text!r})")
            continue
        if m.group(1) not in names:
            names.append(m.group(1))
    return names


def build(root, inv):
    """(entries, errors). entries: key → dict(english, places, context)."""
    errors = []
    entries = {}

    def add(key, english, place, ctx):
        e = entries.get(key)
        if e is None:
            entries[key] = {"english": english, "places": [place], "ctx": [ctx]}
        else:
            if e["english"] != english:
                errors.append(f"the key {key} has two English texts: {show(e['english'])} at {e['places'][0]} and "
                              f"{show(english)} at {place}")
            e["places"].append(place)
            e["ctx"].append(ctx)

    for c in read_calls(root, inv, errors):
        add(c.key, c.english, c.place, {"element": c.kind, "view": c.view, "member": c.member, "file": c.file,
                                        "function": UNKNOWN, "buttonAction": c.button})
    for key, english, element, function, source in read_stage_b(root):
        add(key, english, source, {"element": element or UNKNOWN, "view": UNKNOWN, "member": UNKNOWN, "file": source,
                                   "function": function or UNKNOWN, "buttonAction": None})
    for key, e in entries.items():
        where = e["places"][0]
        if not KEY_RE.match(key) or len(key) > KEY_MAX:
            errors.append(f"{where}: the key {key!r} breaks the naming pattern (lower camelCase dotted segments, "
                          f"area.screen.element: {KEY_RE.pattern}, at most {KEY_MAX} characters)")
        texts = [e["english"]] if isinstance(e["english"], str) else [e["english"]["one"], e["english"]["other"]]
        names = []
        for t in texts:
            if not 1 <= len(t) <= TEXT_MAX:
                errors.append(f"{where}: the English text of {key} has {len(t)} characters (1-{TEXT_MAX})")
            for n in placeholders_of(t, errors, where):
                if n not in names:
                    names.append(n)
        e["placeholders"] = names
    return entries, errors


def show(english):
    return json.dumps(english, ensure_ascii=False)


def table_text(entries):
    texts = {}
    for key in sorted(entries):
        texts[key] = entries[key]["english"]
    doc = dict(HEADER)
    doc["texts"] = texts
    return json.dumps(doc, ensure_ascii=False, indent=2) + "\n"


# ---- the context file ----

FIELD_ORDER = ["element", "screen", "function", "source", "buttonAction", "alsoAt", "placeholders", "doNotTranslate",
               "keepTerms", "screenshots"]


def known_context(key, e):
    first = e["ctx"][0]
    screen = UNKNOWN
    if first["view"] != UNKNOWN:
        screen = first["view"] + (" › " + first["member"] if first["member"] != UNKNOWN else "")
    source = first["file"]
    if first["member"] != UNKNOWN:
        source += f" ({first['member']})"
    out = {"element": first["element"], "screen": screen, "function": first["function"], "source": source}
    if first.get("buttonAction"):
        out["buttonAction"] = first["buttonAction"]
    also = []
    for c in e["ctx"][1:]:
        s = c["file"] + (f" ({c['member']})" if c["member"] != UNKNOWN else "")
        if s != source and s not in also:
            also.append(s)
    if also:
        out["alsoAt"] = also
    out["placeholders"] = {n: "" for n in e["placeholders"]}
    out["doNotTranslate"] = False
    out["keepTerms"] = []
    out["screenshots"] = []
    return out


def empty(value):
    return value is None or value == "" or value == UNKNOWN or value == [] or value == {}


def merge_entry(old, new):
    """Fields a person filled in stay; empty or `unknown` ones take what the script knows."""
    if not isinstance(old, dict):
        old = {}
    merged = dict(old)
    for field, value in new.items():
        cur = old.get(field)
        if field == "placeholders":
            cur = dict(cur) if isinstance(cur, dict) else {}
            for name, meaning in value.items():
                cur.setdefault(name, meaning)
            merged[field] = cur
        elif field == "doNotTranslate":
            merged.setdefault(field, value)
        elif field not in old or empty(cur):
            merged[field] = value
    ordered = {f: merged[f] for f in FIELD_ORDER if f in merged}
    ordered.update({f: v for f, v in merged.items() if f not in ordered})
    return ordered


def context_text(entries, existing, prune):
    out = {}
    for key in set(entries) | set(existing):
        if key in entries:
            out[key] = merge_entry(existing.get(key), known_context(key, entries[key]))
        elif not prune:
            out[key] = existing[key]
    return json.dumps({k: out[k] for k in sorted(out)}, ensure_ascii=False, indent=2) + "\n"


def read_existing_context(root):
    path = os.path.join(root, CONTEXT_PATH)
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    return data if isinstance(data, dict) else {}


def read_text(path):
    return open(path, encoding="utf-8").read() if os.path.exists(path) else None


def coverage(root):
    """{file name: (language, missing keys, keys the English lacks)} for each shipped language file of Resources/Languages/.

    A core file is held against the English table. A file that translates a recipe is held against the keys of its own
    context list (`Languages/context/<recipe id>.json`, when there is one); with none, only its extra keys cannot be told."""
    folder = os.path.join(root, os.path.dirname(TABLE_PATH))
    out = {}
    english = None
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if not name.endswith(".openorbital-recipe"):
            continue
        with open(os.path.join(folder, name), encoding="utf-8") as fh:
            data = json.load(fh)
        if data.get("kind") != "language":
            continue
        texts = set(data.get("texts", {}))
        if data.get("translates") == "core":
            if data.get("language") == "en":
                english = texts
                continue
            out[name] = (data.get("language"), texts)
        else:
            ctx = os.path.join(root, "Languages", "context", str(data.get("translates")) + ".json")
            known = set(json.load(open(ctx, encoding="utf-8"))) if os.path.exists(ctx) else None
            out[name] = (data.get("language"), texts, known)
    report = {}
    for name, value in out.items():
        language, texts = value[0], value[1]
        base = english if len(value) == 2 else value[2]
        if base is None:
            report[name] = (language, [], [])
            continue
        report[name] = (language, sorted(base - texts), sorted(texts - base))
    return report


def print_coverage(root):
    report = coverage(root)
    if not report:
        print("strings-export: no language besides English ships yet")
        return
    for name, (language, missing, extra) in report.items():
        print(f"{name} ({language}): {len(missing)} key(s) not translated yet" + (f", {len(extra)} unknown to the English" if extra else ""))
        for key in missing:
            print("  " + key)
        for key in extra:
            print("  not in the English: " + key)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--root", default=os.path.join(HERE, "..", ".."))
    ap.add_argument("--check", action="store_true", help="write nothing; fail when the committed files are stale or "
                                                          "a call cannot be read")
    ap.add_argument("--coverage", action="store_true", help="list, per shipped language file, the keys not translated yet")
    ap.add_argument("--prune", action="store_true", help="drop context entries whose key no longer exists")
    args = ap.parse_args(argv)
    root = os.path.abspath(args.root)
    if args.coverage:
        print_coverage(root)
        return 0
    inv = load_inventory()
    entries, errors = build(root, inv)

    table = table_text(entries)
    existing = read_existing_context(root)
    context = context_text(entries, existing, args.prune)
    table_path, context_path = os.path.join(root, TABLE_PATH), os.path.join(root, CONTEXT_PATH)
    stale = sorted(set(existing) - set(entries))

    if args.check:
        problems = list(errors)
        if not errors:
            if read_text(table_path) != table:
                problems.append(f"{TABLE_PATH} differs from the code (a text was added, changed or removed)")
            missing = sorted(set(entries) - set(existing))
            if missing:
                problems.append(f"{CONTEXT_PATH} has no entry for {len(missing)} key(s): " + ", ".join(missing[:5]) +
                                (" …" if len(missing) > 5 else ""))
        if problems:
            print("Text table check failed:", file=sys.stderr)
            for p in problems:
                print("  " + p, file=sys.stderr)
            print(f"\nFix the calls named above, then regenerate both files with one command:\n  {REGENERATE}\n"
                  f"and commit {TABLE_PATH} and {CONTEXT_PATH}.", file=sys.stderr)
            return 1
        if stale:
            print(f"note: {len(stale)} context entr{'y' if len(stale) == 1 else 'ies'} name keys the code no longer "
                  f"has (run {REGENERATE} --prune to drop them)", file=sys.stderr)
        print(f"strings-export: {len(entries)} keys, table and context up to date")
        return 0

    if errors:
        print("Text table not written:", file=sys.stderr)
        for p in errors:
            print("  " + p, file=sys.stderr)
        return 1
    for path, text in ((table_path, table), (context_path, context)):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if read_text(path) != text:
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(text)
    note = f"; {len(stale)} stale context entr{'y' if len(stale) == 1 else 'ies'} kept (--prune drops them)" \
        if stale and not args.prune else ""
    print(f"strings-export: {len(entries)} keys written to {TABLE_PATH} and {CONTEXT_PATH}{note}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
