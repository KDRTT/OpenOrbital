#!/usr/bin/env python3
"""List every user-visible string literal in the Swift sources (developer tool, stage C "Languages").

Usage:
  scripts/dev/strings-inventory.py [--root DIR] [--include-skipped] [--summary]
  scripts/dev/strings-inventory.py --fail-on-visible --allow Languages/not-converted.json     (the commit gate)
  scripts/dev/strings-inventory.py --fail-on-logic-text --logic-allow Languages/logic-on-text.json
  scripts/dev/strings-inventory.py --update-allow [--allow FILE] [--logic-allow FILE]         (shrink the lists)
  scripts/dev/strings-inventory.py --init-allow --allow FILE                                  (first creation only)

Writes JSON to standard output: one entry per visible literal with file, line, target, kind, the call it sits in,
the argument label, the enclosing type and member, a button's action, whether it has interpolation, whether it is
joined to other pieces with `+`, a plural hint, and whether it is drawn on the device. What the code cannot tell is
"unknown". `--include-skipped` adds the literals judged invisible, with the reason, so the rules can be audited.
`--summary` prints counts instead of JSON.

The gate (`--fail-on-visible --allow FILE`): exits 1 when a visible literal is neither inside `tr(` / `trf(` /
`trPlural(`, nor asked through `StageBText.`, nor on the allow list. The allow list is a JSON list of
`{"file", "text", "count"}` (no line numbers, so moving a line breaks nothing). It is a ratchet: it also fails when an
entry has no matching literal any more, or fewer than its count, so the list can only shrink and stays true.
Every entry also needs a `reason` from REASONS (identifier, fileName, otherProductLabel, productName, technical,
developerOnly, storedName); an entry without one, or with another word, fails the gate. `--update-allow` keeps reasons.
`--update-allow` rewrites the list by removing or lowering such entries; it never adds an entry and never raises a
count (a new literal must be wrapped in `tr(...)`). `--init-allow` writes a list from today's literals, and only when
the file does not exist yet.

The logic check (`--fail-on-logic-text --logic-allow FILE`): reports code that reads a shown text to decide something
(`summary(app).hasPrefix("New")`): a comparison, `hasPrefix`, `hasSuffix` or `contains` against a literal that is a
shown text, or whose left side is named like a shown text (title, label, summary, ...). Known cases sit in a list with
the same ratchet, keyed by file + the code line + count.

Not shown to a user, so skipped: identifiers and settings keys, SF Symbol names, log lines (print, NSLog, log, report),
comparisons and switch patterns, JSON field names in the validator, paths, URLs, bundle ids, keystroke and action
texts, format strings without words, literals inside the lookup call itself (`tr(...)`).

The rules are heuristics over a small hand-written Swift lexer, not a compiler. Read `--include-skipped` output when
a count looks wrong. Never called by the app.
"""
import argparse
import json
import os
import re
import sys
from collections import Counter

# The run-time lookup once stage C is built (keys inside it are not visible text).
LOOKUP_CALLS = {"tr", "trf", "trPlural"}

# Core code names JSON fields, error fields and problem codes as plain single-token arguments of these calls
# (`RecipeError.badValue("id", ...)`, `fields.path("keys")`, `Problem(code: "not-json", ...)`): never shown text.
FIELD_CALLS = {"badValue", "missing", "wrongType", "tooMany", "duplicate", "textLength", "badBlockKeys", "alreadyLoaded",
               "format", "Problem"}
FIELD_LABELS = {"at", "field", "code"}

# Why a literal stays on the allow list (Languages/not-converted.json): every entry needs one of these.
REASONS = {
    "identifier": "a stored raw value, field name, path, code or lookup key",
    "fileName": "a file or folder name on disk",
    "otherProductLabel": "another product's own label, quoted as it is (for example 3DxWare's menu)",
    "productName": "a product or technology name that is never translated",
    "technical": "a hex format, a tab character, a parsed foreign output",
    "developerOnly": "sample data of the snapshot tool and other developer-only screens",
    "storedName": "a default name saved into the user's own data",
}

LOG_CALLS = {"print", "NSLog", "log", "debug", "report", "os_log", "fatalError", "precondition", "preconditionFailure",
             "assert", "assertionFailure", "debugPrint", "Data", "trace", "note"}
SKIP_CALLS = {"Image", "NSImage", "URL", "Name", "DispatchQueue", "KeyShortcut", "hasPrefix", "hasSuffix", "contains",
              "range", "components", "split", "replacingOccurrences", "appendingPathComponent", "Selector", "NSSound",
              "UserDefaults", "BlockColour", "URLQueryItem", "NSAppearance", "Notification", "LineArtKey", "Bundle",
              "url", "image", "removePersistentDomain", "dictionary", "object", "bool", "integer", "double", "set",
              "removeObject", "SolidCraftKey", "Resources", "Driver", "keystroke", "command", "line", "hex", "lucide",
              "key", "dropFirst", "starts", "firstIndex", "trimmingCharacters", "NSPredicate", "CharacterSet", "UTType", "post",
              "addObserver", "NSRegularExpression", "matches", "regex", "SVGPath", "parse", "icon", "named"}
# JSON field accessors of the recipe validators: their argument is a field name.
JSON_ACCESSORS = {"path", "string", "optionalText", "optionalString", "optionalObject", "optionalArray", "optionalBool",
                  "optionalInt", "int", "text", "array", "object", "bool", "rest", "needsDriver", "onlyForKeys", "field",
                  "require", "optional", "requireText", "number", "optionalNumber", "hexID", "shape", "list"}
SKIP_LABELS = {"systemImage", "systemName", "systemSymbolName", "forKey", "forResource", "withExtension", "ofType",
               "suiteName", "fileURLWithPath", "atPath", "separator", "of", "with", "id", "kind", "hex", "identifier",
               "bundleIdentifier", "withBundleIdentifier", "keyEquivalent", "key", "glyph", "app", "icon", "symbol",
               "run", "forName", "byAppendingPathComponent", "path", "named", "layer", "device", "module",
               "accessibilityDescription", "tag", "defaultsKey", "settingsKey", "prefix", "domain"}
SWIFTUI = {"Text": "swiftui.text", "Label": "swiftui.label", "Button": "swiftui.button", "Toggle": "swiftui.toggle",
           "ToggleRow": "swiftui.toggle", "Picker": "swiftui.picker", "Section": "swiftui.section-header",
           "LabeledContent": "swiftui.labeled-content", "TextField": "swiftui.field-placeholder",
           "SecureField": "swiftui.field-placeholder", "Menu": "swiftui.menu", "Stepper": "swiftui.stepper",
           "Banner": "custom-view.banner", "CheckRow": "custom-view.check-row", "FormNote": "custom-view.note",
           "SliderRow": "custom-view.slider-row", "SwatchRow": "custom-view.swatch-row", "ButtonRow": "custom-view.row",
           "KeyGroupRow": "custom-view.row", "ScreenRow": "custom-view.row", "help": "swiftui.help",
           "accessibilityLabel": "accessibility", "accessibilityHint": "accessibility", "navigationTitle": "swiftui.title",
           "alert": "alert", "confirmationDialog": "alert", "ControlGroup": "swiftui.other", "GroupBox": "swiftui.other",
           "DisclosureGroup": "swiftui.other", "Link": "swiftui.link", "chooseApp": "appkit.open-panel"}
APPKIT = {"NSMenuItem": "appkit.menu", "NSMenu": "appkit.menu", "addItem": "appkit.menu", "add": "appkit.menu",
          "addButton": "alert", "show": "appkit.window-title", "NSAttributedString": "device.drawn",
          "tile": "device.drawn", "center": "device.drawn", "left": "device.drawn", "draw": "device.drawn",
          "singleLine": "device.drawn", "fit": "device.drawn"}
PROPERTY_KINDS = {"messageText": "alert", "informativeText": "alert", "title": "appkit.window-title",
                  "prompt": "appkit.open-panel", "message": "message", "fileMessage": "message",
                  "nameFieldStringValue": "appkit.open-panel", "toolTip": "swiftui.help", "lastError": "error",
                  "usageDetail": "setup-check", "status": "message", "note": "device.drawn", "stringValue": "message"}
DEVICE_FILES = {"ScreenRenderer.swift", "TitleFitter.swift", "IconRenderer.swift"}
ERROR_FILES = {"Recipe.swift", "RecipeValidator.swift", "RecipeValidator+Device.swift"}
JSON_FILES = ERROR_FILES | {"DeviceRecipe.swift", "LayoutFile.swift", "DeviceDrivers.swift", "RecipeRegistry.swift"}
# Lower-case single words count as text only in these files (device and setup wording); elsewhere they are ids.
LOWER_VISIBLE = {"ScreenRenderer.swift", "SetupChecks.swift"}
# Members whose text is never shown (only read by tests).
MEMBER_SKIP = {"problems"}
VERBS_IN_S = {"is", "has", "does", "opens", "runs", "sends", "needs", "lies", "names", "comes", "shows", "was", "its",
              "holds", "plays", "says", "works", "goes", "takes", "keeps", "gets", "this"}
PATH_DATA_RE = re.compile(r"^[MLCZ0-9 .,\-]+$")
SHORTCUT_RE = re.compile(r"^((cmd|shift|opt|ctrl|alt)\+)+\S+$")
# Files whose plain returned or assigned literals are user text (labels, sentences).
VISIBLE_BY_DEFAULT = {"ScreenRenderer.swift", "SetupChecks.swift", "ActionText.swift", "EnterpriseKeyActions.swift",
                      "SpecialActions.swift", "BridgeAxes.swift", "DeviceKind.swift", "CadMouseSettings.swift",
                      "SpaceMouseWirelessSettings.swift", "ModuleCatalog.swift", "ProviderScreens.swift",
                      "DeviceLayouts.swift", "Layouts.swift", "BuiltBlock.swift", "IconSet.swift", "Focus.swift",
                      "Recipe.swift", "RecipeValidator.swift", "RecipeValidator+Device.swift"}
UI_TARGETS = {"OpenOrbitalSettingsUI", "OpenOrbital", "OpenOrbitalPane"}

IDENT_RE = re.compile(r"^[A-Za-z0-9_.:/@+#%\-*?=\[\]<>|~$]+$")
SYMBOL_RE = re.compile(r"^[a-z0-9]+(\.[a-z0-9]+)+$")
PLURAL_RE = re.compile(r"\\\([^)]*\)\s+\w+\(s\)|\(s\)|\bblocks?\\\(|== 1 \?")


class Lit:
    def __init__(self, start, end, text, nested_in=None):
        self.start, self.end, self.text, self.nested_in = start, end, text, nested_in


def lex(src):
    """Returns (literals, code_mask): string literals with offsets, and the source with comments and strings blanked."""
    lits, out = [], list(src)
    i, n = 0, len(src)

    def blank(a, b):
        for k in range(a, b):
            if out[k] != "\n":
                out[k] = " "

    def read_string(i, hashes, nested_in):
        """i points at the opening quote(s). Returns end index (after closing)."""
        start = i - hashes
        triple = src.startswith('"""', i)
        q = '"""' if triple else '"'
        i += len(q)
        close = q + "#" * hashes
        esc = "\\" + "#" * hashes
        while i < n:
            if src.startswith(esc, i):
                j = i + len(esc)
                if j < n and src[j] == "(":
                    depth, j = 1, j + 1
                    while j < n and depth:
                        c = src[j]
                        if c == '"' or (c == "#" and src.startswith('#"', j)):
                            h = 0
                            while src[j + h] == "#":
                                h += 1
                            j = read_string(j + h, h, start)
                            continue
                        if c == "(":
                            depth += 1
                        elif c == ")":
                            depth -= 1
                        j += 1
                    i = j
                    continue
                i = j + 1
                continue
            if src.startswith(close, i):
                end = i + len(close)
                lits.append(Lit(start, end, src[start:end], nested_in))
                return end
            if not triple and src[i] == "\n":
                return i
            i += 1
        return n

    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            blank(i, j)
            i = j
        elif src.startswith("/*", i):
            depth, j = 1, i + 2
            while j < n and depth:
                if src.startswith("/*", j):
                    depth, j = depth + 1, j + 2
                elif src.startswith("*/", j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            blank(i, j)
            i = j
        elif c == '"' or (c == "#" and re.match(r'#+"', src[i:i + 8])):
            h = 0
            while src[i + h] == "#":
                h += 1
            j = read_string(i + h, h, None)
            i = j
        else:
            i += 1
    for lit in lits:
        if lit.nested_in is None:
            blank(lit.start, lit.end)
    return lits, "".join(out)


def line_of(src, pos, cache={}):
    key = id(src)
    if key not in cache:
        starts, k = [0], src.find("\n")
        while k >= 0:
            starts.append(k + 1)
            k = src.find("\n", k + 1)
        cache.clear()
        cache[key] = starts
    import bisect
    return bisect.bisect_right(cache[key], pos)


def build_stack_index(code):
    """For every offset, the open-bracket stack is needed; we record events and replay lazily."""
    events = []  # (pos, char)
    for m in re.finditer(r"[(){}\[\]]", code):
        events.append((m.start(), m.group()))
    return events


DECL_RE = re.compile(r"\b(struct|class|enum|extension|protocol)\s+([A-Za-z_][\w.]*)|"
                     r"\b(func|var|init|subscript)\b\s*([A-Za-z_]\w*)?")


def open_stack_at(code, events, pos):
    stack = []
    for p, ch in events:
        if p >= pos:
            break
        if ch in "({[":
            stack.append((p, ch))
        else:
            if stack:
                stack.pop()
    return stack


def name_before(code, p):
    """Identifier (call name) right before the bracket at p, and the receiver chain."""
    j = p - 1
    while j >= 0 and code[j] in " \t":
        j -= 1
    while j >= 0 and code[j] in "?!":
        j -= 1
    end = j + 1
    while j >= 0 and (code[j].isalnum() or code[j] in "_."):
        j -= 1
    chain = code[j + 1:end]
    if not chain:
        return "", ""
    parts = chain.split(".")
    return parts[-1], chain


def decl_for_brace(code, p):
    """What a '{' at p opens: (kind, name) for a type or member declaration, else None."""
    k = p - 1
    seg_start = max(code.rfind("\n", 0, max(0, p - 400)), 0)
    seg = code[seg_start:p]
    # cut at the last statement boundary that is not inside parentheses
    last = None
    for m in DECL_RE.finditer(seg):
        last = m
    if not last:
        return None
    tail = seg[last.end():]
    # a declaration's brace follows its signature; reject if another '{' or '}' sits between
    if "{" in tail or "}" in tail:
        return None
    if last.group(1):
        return ("type", last.group(2))
    return ("member", last.group(4) or last.group(3))


def classify(path, target, src, code, events, lit, lookup_text):
    fname = os.path.basename(path)
    raw = lit.text
    body = re.sub(r'^#*"""|"""#*$|^#*"|"#*$', "", raw)
    interp = "\\(" in body or "\\#(" in body
    plain = re.sub(r"\\#?\([^)]*\)", "", body)
    info = {"file": os.path.relpath(path), "line": line_of(src, lit.start), "target": target, "text": body,
            "interpolation": interp, "nested": lit.nested_in is not None}
    stack = open_stack_at(code, events, lit.start)
    # call context: innermost named '(' walking out through unnamed '(' and '{' that sit directly inside a '('
    call, chain, call_pos = "", "", None
    k = len(stack) - 1
    while k >= 0:
        p, ch = stack[k]
        if ch == "(":
            nm, ch_ = name_before(code, p)
            if nm and nm not in {"if", "while", "guard", "switch", "return", "in", "case"}:
                call, chain, call_pos = nm, ch_, p
                break
        elif ch == "{":
            if not (k > 0 and stack[k - 1][1] == "("):
                break
        elif ch == "[":
            pass
        k -= 1
    # enclosing type and member
    view, member = "unknown", "unknown"
    for p, ch in reversed(stack):
        if ch == "{":
            d = decl_for_brace(code, p)
            if d and d[0] == "member" and member == "unknown":
                member = d[1]
            if d and d[0] == "type":
                view = d[1]
                break
    info.update({"call": call or "none", "view": view, "member": member})
    before = code[max(0, lit.start - 200):lit.start]
    after = code[lit.end:lit.end + 80]
    prev = before.rstrip()
    nxt = after.lstrip()
    label_m = re.search(r"([A-Za-z_]\w*)\s*:\s*$", prev)
    line_text = src[src.rfind("\n", 0, lit.start) + 1:lit.start]
    is_case_line = re.match(r"\s*(case|default)\b", line_text) is not None
    label = label_m.group(1) if (label_m and not is_case_line and stack and stack[-1][1] == "(") else None
    info["argLabel"] = label or "none"
    joined = prev.endswith("+") or nxt.startswith("+") or bool(re.match(r"\+\s*\(", nxt))
    info["joined"] = joined
    # A count in the text: a "== 1 ?" choice inside it or around it, or a number followed by a plural noun.
    around = src[max(0, lit.start - 40):lit.start]
    info["pluralHint"] = bool(re.search(r"(==|<=) \[?1\]? \?", raw) or re.search(r"count == 1 \?\s*$", around)
                              or any(w not in VERBS_IN_S for w in re.findall(
                                  r"\\\([^()]*(?:\([^()]*\))?[^()]*\)\s+([a-z]+s)\b", raw)))

    def skip(reason):
        info["visible"], info["reason"] = False, reason
        return info

    if lit.nested_in is not None and not re.search(r"[A-Za-z]{2}", plain):
        return skip("no-words")
    if not re.search(r"[A-Za-z]", plain):
        return skip("no-letters")
    if call in LOOKUP_CALLS or chain.startswith("StageBText."):
        return skip("lookup-key")
    if re.search(r"(==|!=|~=)\s*$", prev) or re.match(r"(==|!=)", nxt):
        return skip("comparison")
    if is_case_line and re.match(r"[:,]", nxt) and not re.search(r"\breturn\b|[^,:\s]\s*:\s*$", prev[-1:] if False else ""):
        # `case "a", "b":` pattern (a literal right after `case` or `,` and followed by `:` or `,`)
        if re.search(r"(\bcase|,)\s*$", prev):
            return skip("switch-pattern")
    if re.search(r"\bcase\s+\w+\s*=\s*$", prev) or (is_case_line and re.search(r",\s*\w+\s*=\s*$", prev)):
        if re.match(r"^[a-z]", plain) and fname not in LOWER_VISIBLE:
            return skip("identifier")
        info["kind"] = "enum-raw-value"
    if call in LOG_CALLS or re.search(r"\b(log|debug|report)\?\s*\(\s*$", prev):
        return skip("log")
    if fname == "main.swift" or fname == "Snapshot.swift" or "/scripts/" in path:
        return skip("developer-cli")
    if call in SKIP_CALLS:
        return skip("call:" + call)
    if label in SKIP_LABELS:
        return skip("label:" + label)
    if call == "string" and "URL" in chain:
        return skip("url")
    if re.match(r"^[0-9A-F]{4}:[0-9A-F]{4}$", plain.strip()):
        return skip("device-id")
    if plain.lstrip().startswith("<"):
        return skip("markup")
    if fname in JSON_FILES and stack and stack[-1][1] == "[" and " " not in plain.strip():
        return skip("allowed-values")
    if member in MEMBER_SKIP:
        return skip("not-shown")
    if re.search(r"\[\s*$", prev) and re.match(r"\]", nxt):
        return skip("subscript-key")
    if PATH_DATA_RE.match(plain) or SHORTCUT_RE.match(plain.strip()):
        return skip("path-data-or-shortcut")
    if len(plain.strip()) < 2:
        return skip("single-character")
    if " " not in plain.strip() and re.search(r"[\[\]{}^$]", plain):
        return skip("regex")
    if re.match(r"^\w+:$", plain.strip()):
        return skip("identifier")
    if fname in JSON_FILES and call in JSON_ACCESSORS:
        return skip("json-field")
    if target == "OpenOrbitalCore" and " " not in plain.strip() and (call in FIELD_CALLS or call in JSON_ACCESSORS
                                                                      or label in FIELD_LABELS):
        return skip("field-argument")
    if target == "OpenOrbitalCore" and re.match(r"^\.\w+$", plain.strip()):
        return skip("path-suffix")  # `path + ".id"`
    if re.match(r"^\s*\]", nxt) and not stack:
        pass
    if stack and stack[-1][1] == "[" and re.match(r":", nxt):
        return skip("dictionary-key")
    if re.match(r"(https?://|x-apple|/|~/|com\.|io\.|org\.|key:|media:|open:|system:|command:|layer:|provider)", plain):
        return skip("path-url-or-action")
    if SYMBOL_RE.match(plain.strip()):
        return skip("identifier-or-symbol")
    if re.match(r"^\s*\.?\s*(rawValue|hasPrefix)", nxt):
        return skip("identifier")
    if call == "format" or label == "format":
        if not re.search(r"[A-Za-z]{3}", re.sub(r"%[-0-9.]*[a-zA-Z@]", "", plain)):
            return skip("format-string")
    words = plain.strip()
    single = " " not in words
    if re.search(r"\bstatic\s+let\s+\w*(Key|key|ID|Id|domain|Prefix|prefix|suite|Suite|Name|App|app)\w*\s*=\s*$", prev) \
            or re.search(r"\blet\s+\w*(Key|key|ID|prefix|suite)\s*=\s*$", prev):
        return skip("settings-key-or-id")
    # kind
    kind = info.get("kind")
    if not kind:
        if call in SWIFTUI:
            kind = SWIFTUI[call]
        elif call in APPKIT and (call not in {"draw", "center", "left", "fit", "singleLine", "tile", "NSAttributedString"}
                                 or fname in DEVICE_FILES):
            kind = APPKIT[call]
        elif re.search(r"\.(\w+)\s*=\s*$", prev) and re.search(r"\.(\w+)\s*=\s*$", prev).group(1) in PROPERTY_KINDS:
            kind = PROPERTY_KINDS[re.search(r"\.(\w+)\s*=\s*$", prev).group(1)]
        elif re.search(r"\b(\w+)\s*=\s*$", prev) and re.search(r"\b(\w+)\s*=\s*$", prev).group(1) in PROPERTY_KINDS:
            kind = PROPERTY_KINDS[re.search(r"\b(\w+)\s*=\s*$", prev).group(1)]
        elif not call and re.search(r"\.?(\w+)\s*=(?!=)[^=]*$", line_text) and \
                re.search(r"\.?(\w+)\s*=(?!=)[^=]*$", line_text).group(1) in PROPERTY_KINDS:
            kind = PROPERTY_KINDS[re.search(r"\.?(\w+)\s*=(?!=)[^=]*$", line_text).group(1)]
        elif label in ("title", "detail") and fname == "SetupChecks.swift":
            kind = "setup-check"
        elif call.startswith("RecipeError") or chain.startswith("RecipeError") or call in {
                "badValue", "badDevice", "badBlockKeys", "tooMany", "missing", "wrongType", "duplicate",
                "alreadyLoaded", "needsProvider", "textLength", "RouteError", "LayoutFileError"} \
                or re.search(r"\bthrow\b[^\n]*$", prev):
            kind = "error"
        elif member in {"description", "errorDescription", "localizedDescription"} or fname in ERROR_FILES:
            kind = "error"
        elif fname in DEVICE_FILES:
            kind = "device.drawn"
        elif re.search(r"(\breturn|\?\?|[?:]|=|\bin|\(|,)\s*$", prev) or is_case_line or call:
            kind = "computed-label"
        else:
            kind = "unknown"
    if fname in DEVICE_FILES:
        kind = "device.drawn"
    if kind == "error" and single and re.match(r"^[a-z]", words) and fname in ERROR_FILES:
        return skip("field-path")
    # lower-case single words outside a clear UI context are identifiers
    clear_ui = kind.startswith(("swiftui", "custom-view", "appkit", "alert", "device", "setup", "accessibility",
                                "enum-raw-value", "error"))
    if single and not clear_ui:
        if re.match(r"^[a-z0-9]", words) and fname not in LOWER_VISIBLE:
            return skip("identifier")
        if IDENT_RE.match(words) and re.search(r"[a-z][A-Z]|[._]", words):
            return skip("identifier")
    if target not in UI_TARGETS and fname not in VISIBLE_BY_DEFAULT and not clear_ui:
        return skip("not-ui-target")
    if kind == "unknown" and target not in UI_TARGETS:
        return skip("unknown-context-outside-ui")
    if call in ("Text", "Label", "Button", "Toggle", "Picker") and re.match(r"^\s*verbatim", label or ""):
        return skip("verbatim")
    info["visible"] = True
    info["kind"] = kind
    info["device"] = kind == "device.drawn"
    # a button's action: the trailing closure or the action: argument
    if call == "Button" and call_pos is not None:
        depth, j = 0, call_pos
        while j < len(code):
            if code[j] == "(":
                depth += 1
            elif code[j] == ")":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        rest = code[j + 1:j + 200]
        m = re.match(r"\s*\{([^{}]*)\}", rest)
        inside = code[call_pos:j]
        a = re.search(r"action:\s*([^,)]+)", inside)
        info["buttonAction"] = (m.group(1).strip() if m else (a.group(1).strip() if a else "unknown"))[:120]
    return info


def target_of(path, root):
    rel = os.path.relpath(path, os.path.join(root, "Sources"))
    return rel.split(os.sep)[0]


def scan(root):
    """All literals of Sources/ classified, plus the lexed sources (for the logic check)."""
    entries, sources = [], {}
    for dirpath, _, files in os.walk(os.path.join(root, "Sources")):
        for f in sorted(files):
            if not f.endswith(".swift"):
                continue
            path = os.path.join(dirpath, f)
            src = open(path, encoding="utf-8").read()
            lits, code = lex(src)
            rel = os.path.relpath(path, root)
            sources[rel] = (src, code, lits)
            events = build_stack_index(code)
            target = target_of(path, root)
            for lit in lits:
                e = classify(rel, target, src, code, events, lit, None)
                e["file"] = rel
                entries.append(e)
    entries.sort(key=lambda e: (e["file"], e["line"]))
    return entries, sources


# ---- allow lists (a ratchet) ----

def read_list(path):
    """{(file, text): count}; a missing count means 1, repeated entries add up."""
    if not os.path.exists(path):
        return {}
    out = Counter()
    for a in json.load(open(path, encoding="utf-8")):
        out[(a["file"], a["text"])] += int(a.get("count", 1))
    return dict(out)


def read_reasons(path):
    """{(file, text): reason or None} of an allow list (the first entry's reason wins)."""
    out = {}
    if os.path.exists(path):
        for a in json.load(open(path, encoding="utf-8")):
            out.setdefault((a["file"], a["text"]), a.get("reason"))
    return out


def write_list(path, counts, reasons=None):
    """Writes the list; with `reasons` (a dict, possibly empty) every row carries its `reason` when it has one."""
    rows = []
    for (f, t), n in sorted(counts.items()):
        if n > 0:
            row = {"file": f, "text": t, "count": n}
            if reasons is not None and reasons.get((f, t)):
                row["reason"] = reasons[(f, t)]
            rows.append(row)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(rows, fh, indent=1, ensure_ascii=False)
        fh.write("\n")
    return len(rows)


def bad_reasons(path, counts):
    """Entries of the allow list without a reason from REASONS: [((file, text), reason or None)]."""
    reasons = read_reasons(path)
    return [(k, reasons.get(k)) for k in sorted(counts) if counts[k] > 0 and reasons.get(k) not in REASONS]


def compare(found, allowed):
    """found: {key: [lines]}. Returns (new, stale): new = [(key, extra count, lines)], stale = [(key, allowed, found)]."""
    new, stale = [], []
    for key, lines in sorted(found.items()):
        have = allowed.get(key, 0)
        if len(lines) > have:
            new.append((key, len(lines) - have, lines))
    for key, have in sorted(allowed.items()):
        n = len(found.get(key, []))
        if n < have:
            stale.append((key, have, n))
    return new, stale


# ---- the logic-on-text check ----

SHOWN_NAME = re.compile(r"(title|label|summary|displayName|caption|subtitle|heading|detail|message|status|name|"
                        r"sentence|headline)s?$", re.I)
STRONG_NAME = re.compile(r"(title|label|summary|displayName|caption|subtitle|heading|headline|sentence)s?$", re.I)
TEST_CALL = re.compile(r"([\w.()\[\]?!]*?)\s*\.(hasPrefix|hasSuffix|contains|localizedCaseInsensitiveContains|"
                       r"caseInsensitiveCompare)\s*\(\s*$")
TEST_OP = re.compile(r"([\w.()\[\]?!$]*?)\s*(==|!=)\s*$")


def last_name(expr):
    expr = re.sub(r"\([^()]*\)$", "", expr)  # drop a call's arguments
    m = re.search(r"([A-Za-z_]\w*)\s*$", expr)
    return m.group(1) if m else ""


def logic_hits(sources, shown):
    """{(file, code line): [line numbers]}: tests of a shown text inside logic."""
    found = {}
    for rel, (src, code, lits) in sources.items():
        lines = src.splitlines()
        for lit in lits:
            if lit.nested_in is not None:
                continue
            body = re.sub(r'^#*"""|"""#*$|^#*"|"#*$', "", lit.text)
            if not re.search(r"[A-Za-z]{2}", body) or "\\(" in body:
                continue
            before = code[max(0, lit.start - 160):lit.start]
            after = code[lit.end:lit.end + 6].lstrip()
            m = TEST_CALL.search(before)
            lhs = m.group(1) if m else None
            if lhs is None:
                m = TEST_OP.search(before)
                if m:
                    lhs = m.group(1)
                elif re.match(r"(==|!=)", after):
                    rest = code[lit.end:lit.end + 80].lstrip()[2:].lstrip()  # literal on the left: read the right side
                    r = re.match(r"[\w.()\[\]?!$]*", rest)
                    lhs = r.group(0) if r else ""
            if lhs is None:
                continue
            name = last_name(lhs)
            by_name = bool(STRONG_NAME.search(name)) or (bool(SHOWN_NAME.search(name)) and body[:1].isupper())
            by_text = len(body.strip()) >= 3 and any(t.startswith(body) or t == body for t in shown) and \
                (body[:1].isupper() or " " in body.strip())
            if by_name or by_text:
                ln = line_of(src, lit.start)
                key = (rel, lines[ln - 1].strip())
                found.setdefault(key, []).append(ln)
    return found


def report_bad_reasons(path, allowed):
    bad = bad_reasons(path, allowed)
    for (f, t), reason in bad:
        print(f'{f}: entry in {path} has {"no reason" if reason is None else "an unknown reason " + repr(reason)}: '
              f'"{t[:90]}"; give it one of: {", ".join(sorted(REASONS))}', file=sys.stderr)
    return bad


def run_list_check(label, found, path, fix_hint, needs_reason=False):
    allowed = read_list(path)
    new, stale = compare(found, allowed)
    reasons_bad = report_bad_reasons(path, allowed) if needs_reason else []
    for (f, t), extra, lns in new:
        print(f'{f}:{lns[0]}: {label} not on the list: "{t[:90]}"' + (f" (x{extra})" if extra > 1 else ""), file=sys.stderr)
        print(f"    fix: {fix_hint}", file=sys.stderr)
    for (f, t), have, n in stale:
        print(f'{f}: stale entry in {path}: "{t[:90]}" (listed {have}, found {n}); run scripts/dev/strings-inventory.py '
              f"--update-allow to shrink the list", file=sys.stderr)
    return new, stale, reasons_bad


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--root", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
    ap.add_argument("--include-skipped", action="store_true")
    ap.add_argument("--summary", action="store_true")
    ap.add_argument("--fail-on-visible", action="store_true",
                    help="exit 1 for a visible literal outside the lookup and the allow list, or a stale allow entry")
    ap.add_argument("--allow", metavar="FILE", help="the allow list of literals not converted yet")
    ap.add_argument("--fail-on-logic-text", action="store_true",
                    help="exit 1 for code that reads a shown text and is not on --logic-allow, or a stale entry")
    ap.add_argument("--logic-allow", metavar="FILE", help="the known list of comparisons on shown texts")
    ap.add_argument("--update-allow", action="store_true",
                    help="remove or lower stale entries in --allow / --logic-allow; never adds; exit 1 if new ones exist")
    ap.add_argument("--init-allow", action="store_true", help="create --allow / --logic-allow from today's code, "
                                                              "only when the file does not exist")
    args = ap.parse_args()
    root = os.path.abspath(args.root)
    entries, sources = scan(root)
    visible = [e for e in entries if e["visible"]]
    for e in visible:
        e.setdefault("kind", "unknown")
        e.setdefault("buttonAction", None)
        e["pluralHint"] = e.get("pluralHint", False)
    gate = args.fail_on_visible or args.fail_on_logic_text or args.update_allow or args.init_allow
    if not gate:
        summary = {
            "visible": len(visible),
            "skipped": len(entries) - len(visible),
            "byTarget": dict(Counter(e["target"] for e in visible).most_common()),
            "byKind": dict(Counter(e["kind"] for e in visible).most_common()),
            "withInterpolation": sum(e["interpolation"] for e in visible),
            "joined": sum(e["joined"] for e in visible),
            "pluralHints": sum(e["pluralHint"] for e in visible),
            "drawnOnDevice": sum(e["device"] for e in visible),
            "distinctTexts": len({e["text"] for e in visible}),
            "skippedByReason": dict(Counter(e["reason"].split(":")[0] for e in entries if not e["visible"]).most_common()),
        }
        if args.summary:
            json.dump(summary, sys.stdout, indent=2, ensure_ascii=False)
            print()
        else:
            out = {"tool": "scripts/dev/strings-inventory.py", "root": root, "summary": summary,
                   "strings": entries if args.include_skipped else visible}
            json.dump(out, sys.stdout, indent=1, ensure_ascii=False)
            print()
        return
    found_vis = {}
    for e in visible:
        found_vis.setdefault((e["file"], e["text"]), []).append(e["line"])
    shown = {e["text"] for e in visible}
    found_logic = None
    if args.logic_allow:
        found_logic = logic_hits(sources, shown)
    jobs = []
    if args.allow:
        jobs.append(("user-visible text outside the lookup", found_vis, args.allow,
                     "wrap it in tr(\"area.screen.element\", \"English text\") (see docs/history/DESIGN-languages.md), or, if it "
                     "is never translated, ask the maintainer to put it on Languages/not-converted.json with a reason", True))
    if args.logic_allow:
        jobs.append(("code reads a shown text to decide", found_logic, args.logic_allow,
                     "decide on an id or an enum case, never on the words a user sees", False))
    if args.init_allow:
        for _, found, path, _, needs_reason in jobs:
            if os.path.exists(path):
                print(f"{path} exists; --init-allow never overwrites it", file=sys.stderr)
                sys.exit(2)
            n = write_list(path, {k: len(v) for k, v in found.items()}, {} if needs_reason else None)
            print(f"wrote {path}: {n} entries")
        return
    failed = False
    for label, found, path, hint, needs_reason in jobs:
        if args.update_allow:
            allowed = read_list(path)
            new, stale = compare(found, allowed)
            shrunk = {k: min(c, len(found.get(k, []))) for k, c in allowed.items()}
            n = write_list(path, shrunk, read_reasons(path) if needs_reason else None)
            print(f"{path}: {len(stale)} entries removed or lowered, {n} left")
            for (f, t), extra, lns in new:
                print(f'{f}:{lns[0]}: {label} not on the list (--update-allow never adds): "{t[:90]}"', file=sys.stderr)
                print(f"    fix: {hint}", file=sys.stderr)
            failed = failed or bool(new)
            if needs_reason:
                failed = bool(report_bad_reasons(path, shrunk)) or failed
        else:
            new, stale, reasons_bad = run_list_check(label, found, path, hint, needs_reason)
            failed = failed or bool(new or stale or reasons_bad)
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
