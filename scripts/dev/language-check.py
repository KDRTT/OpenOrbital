#!/usr/bin/env python3
"""Checks one shipped language against its glossary (Languages/<tag>/glossary.md). Read only.

    scripts/dev/language-check.py nl            errors, warnings and a count; exit 1 when there is an error
    scripts/dev/language-check.py nl --list     also print every text (English, translation) to read through

Error: a word from the glossary's Avoid column. Warning: a glossary term in the English without its word in the
translation, a lost ellipsis or end mark, a text that is missing, or one whose English changed since it was translated
(the file's `checked` hash). The validator and the tests check placeholders, plural forms and lengths; a person reads.
"""
import fnmatch
import hashlib
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
EXT = ".openorbital-recipe"


def recipe_texts(recipe):
    """A built-in recipe's translatable English, keyed as docs/recipes/language.md lists it."""
    out = {f: recipe.get(f) for f in (("name", "summary", "detail") if recipe["kind"] == "app" else ("name", "brand"))}
    for c in recipe.get("commands", []):
        out[f"command.{c['id']}.label"], out[f"command.{c['id']}.hint"] = c.get("label"), c.get("hint")
    for b in recipe.get("blocks", []):
        out[f"block.{b['kind']}.label"] = b.get("label")
    for k in recipe.get("keys", []) if recipe["kind"] == "device" else []:
        out[f"key.{k['id']}.label"], out[f"key.{k['id']}.does"] = k.get("label"), k.get("does")
    for d in recipe.get("drawings", []):
        for k in d.get("keys", []):
            for f in ("name", "text"):
                out[f"drawing.{d['id']}.key.{k['key']}.{f}"] = k.get(f)
    return {k: v for k, v in out.items() if v}


def glossary(path):
    """The rows of the table under "## Terms": (english, words, avoid, not in)."""
    rows = []
    for line in path.read_text(encoding="utf-8").split("## Terms", 1)[1].splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if not line.startswith("|") or len(cells) < 4 or cells[0] == "English" or set(cells[0]) <= {"-"}:
            continue
        split = lambda c: [w.strip() for w in c.split(",") if w.strip()]
        rows.append((split(re.sub(r"\(.*?\)", "", cells[0])), *map(split, cells[1:4])))
    return rows


def main():
    if len(sys.argv) < 2 or sys.argv[1].startswith("-"):
        sys.exit(__doc__)
    tag, show = sys.argv[1], "--list" in sys.argv
    load = lambda p: json.loads(p.read_text(encoding="utf-8"))
    terms = glossary(ROOT / "Languages" / tag / "glossary.md")
    errors = warnings = count = 0
    for path in sorted((ROOT / "Resources/Languages").glob(f"{tag}.*{EXT}")):
        language = load(path)
        what = language["translates"]
        english = load(ROOT / f"Resources/Languages/en.core{EXT}")["texts"] if what == "core" \
            else recipe_texts(load(ROOT / f"Resources/Recipes/{what}{EXT}"))
        for key, source in english.items():
            notes, name = [], key if what == "core" else f"{what}:{key}"
            if key not in language["texts"]:
                print(f"warn  {name}: missing")
                warnings += 1
                continue
            text = language["texts"][key]
            source = source if isinstance(source, str) else source["other"]
            hashed = language.get("checked", {}).get(key)
            if hashed and hashed != hashlib.sha256(source.encode()).hexdigest()[:8]:
                notes.append(("warn", "the English changed"))
            for form in [text] if isinstance(text, str) else text.values():
                count += 1
                if show:
                    print(f"{name}\n    {source}\n    {form}")
                end = lambda s: s[-1] if s[-1] in "….:?" else ""
                if end(source) != end(form):
                    notes.append(("warn", "ends differently"))
                bare_source, bare = (re.sub(r"\{\w+\}", "§", s).lower() for s in (source, form))
                for names, words, avoid, skip in terms:
                    if name in skip:   # named in full: the word is another product's here (SolidCraft's End Cap)
                        continue
                    for word in avoid:
                        if re.search(rf"\b{re.escape(word.lower())}\b", bare):
                            notes.append(("ERROR", f"uses '{word}': the glossary says {' / '.join(words)}"))
                    if any(fnmatch.fnmatch(name, s) for s in skip):
                        continue
                    if any(re.search(rf"\b{re.escape(n.lower())}s?\b", bare_source) for n in names) \
                            and not any(w.lower() in bare for w in words):
                        notes.append(("warn", f"'{names[0]}' without {' / '.join(words)}"))
            for level, note in dict.fromkeys(notes):
                print(f"{level:5} {name}: {note}\n        {source}\n        {text}")
                errors += level == "ERROR"
                warnings += level == "warn"
    print(f"{tag}: {count} texts, {errors} error(s), {warnings} warning(s)")
    sys.exit(1 if errors or not count else 0)


if __name__ == "__main__":
    main()
