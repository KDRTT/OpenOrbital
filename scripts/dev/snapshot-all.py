#!/usr/bin/env python3
"""Draws every screen of Languages/snapshots.json for translators, with the text keys each one shows. Developer only.

    scripts/dev/snapshot-all.py                      English pictures into build/snapshots/en/
    scripts/dev/snapshot-all.py --language nl        a language the app ships
    scripts/dev/snapshot-all.py --language-file F    a language file that is not added yet
    scripts/dev/snapshot-all.py --language keys      each text's key in its place
    scripts/dev/snapshot-all.py --only NAME          the screens whose file name holds NAME (or the window: "diagnostics")
    scripts/dev/snapshot-all.py --light              the settings screens in the light appearance, into build/snapshots/en-light/
    scripts/dev/snapshot-all.py --write-context      also put the pictures' names into Languages/context/core.json

Beside the pictures, index.json says which keys each picture shows and which pictures show a key
(Sources/OpenOrbitalSettingsUI/SnapshotIndex.swift). At the end the script reports the keys no picture shows.

Safe on a Mac in use. The program is built without the 3Dconnexion driver bridge (OPENORBITAL_NO_NAVLIB=1) into its own
build folder, and runs with a throw-away home folder in a sandbox that refuses: any IOKit device, starting or stopping
another program, the network, Apple events, notices to the running app, the preferences service, reading the user's own
settings, and writing anywhere but the output and the throw-away home.
"""
import argparse
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "Languages" / "snapshots.json"
CONTEXT = ROOT / "Languages" / "context" / "core.json"
ENGLISH = ROOT / "Resources" / "Languages" / "en.core.openorbital-recipe"
BUILD = ROOT / ".build" / "snapshots"


def quoted(path):
    return '"' + str(path).replace("\\", "\\\\").replace('"', '\\"') + '"'


def sandbox_profile(binary, out, home, user_home):
    """The sandbox the program runs in. Later rules win."""
    private = [user_home / "Library/Application Support/OpenOrbital", user_home / "Library/Preferences", user_home / ".claude",
               user_home / "Library/Containers"]
    return "\n".join([
        "(version 1)", "(allow default)",
        "(deny iokit-open*)",
        "(deny network*)",
        "(deny appleevent-send)", "(deny lsopen)",
        "(deny signal)", "(allow signal (target self))",
        "(deny process-fork)",
        f"(deny process-exec*)", f"(allow process-exec* (literal {quoted(binary)}))",
        '(deny mach-lookup (global-name-prefix "com.apple.distributed_notifications"))',
        '(deny mach-lookup (global-name-prefix "com.apple.cfprefsd"))',
        "(deny file-read* " + " ".join(f"(subpath {quoted(p)})" for p in private) + ")",
        "(deny file-write*)",
        f"(allow file-write* (subpath {quoted(out)}) (subpath {quoted(home)}) (literal \"/dev/null\") (literal \"/dev/dtracehelper\"))",
    ])


def environment(home, language, language_file, light=False):
    """Only what the program needs: nothing of the caller's SNAP_ or CSM_ variables."""
    env = {"PATH": "/usr/bin:/bin", "HOME": str(home), "CFFIXED_USER_HOME": str(home), "TMPDIR": str(home) + "/tmp/", "SNAP_LANGUAGE": language}
    if light:
        env["SNAP_LIGHT"] = "1"
    if language_file:
        env["SNAP_LANGUAGE_FILE"] = str(language_file)
    return env


def build():
    env = dict(os.environ, OPENORBITAL_NO_NAVLIB="1")
    command = f"source scripts/toolchain.sh && swift build --scratch-path {BUILD} --product OpenOrbital"
    subprocess.run(["/bin/bash", "-c", command], cwd=ROOT, env=env, check=True, stdout=subprocess.DEVNULL)
    return (BUILD / "debug" / "OpenOrbital").resolve()


def missing_keys(index, english):
    return sorted(set(english) - set(index.get("keys", {})))


def write_context(index, context):
    """Puts the pictures of each key into its `screenshots`; keys without a picture keep what they have."""
    changed = 0
    for key, pictures in index["keys"].items():
        if key in context and context[key].get("screenshots") != pictures:
            context[key]["screenshots"] = pictures
            changed += 1
    return changed


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--language", default=None)
    parser.add_argument("--language-file", type=pathlib.Path)
    parser.add_argument("--only")
    parser.add_argument("--light", action="store_true")
    parser.add_argument("--write-context", action="store_true")
    args = parser.parse_args()
    language_file = args.language_file.resolve() if args.language_file else None
    language = args.language or (json.loads(language_file.read_text(encoding="utf-8"))["language"] if language_file else "en")
    if "/" in language or language.startswith("."):
        sys.exit("not a language: " + language)

    binary = build()
    out = (ROOT / "build" / "snapshots" / (language + ("-light" if args.light else ""))).resolve()
    if not args.only and out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True, exist_ok=True)
    failed = []
    with tempfile.TemporaryDirectory(prefix="openorbital-snapshots-") as folder:
        home = pathlib.Path(folder).resolve()
        (home / "tmp").mkdir()
        (home / "Library" / "Preferences").mkdir(parents=True)
        profile = sandbox_profile(binary, out, home, pathlib.Path.home())
        base = environment(home, language, language_file, args.light)

        def run(name, arguments, extra=None):
            result = subprocess.run(["/usr/bin/sandbox-exec", "-p", profile, str(binary)] + arguments, env=dict(base, **(extra or {})),
                                    cwd=home, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=180)
            if result.returncode != 0:
                failed.append(name)
                print(f"{name}: failed ({result.returncode}): {result.stdout.strip()[-400:]}", file=sys.stderr)

        for screen in json.loads(MANIFEST.read_text(encoding="utf-8"))["screens"]:
            if args.only and args.only not in screen["file"]:
                continue
            extra = dict(screen.get("environment", {}))
            if "status" in screen:
                extra["SNAP_STATUS"] = json.dumps(screen["status"])
            run(screen["file"], ["--snapshot-settings", str(out / (screen["file"] + ".png"))] + screen["arguments"], extra)
        # The other windows; with --only, those whose name holds it ("diagnostics", "device screen").
        for name, option in [("device screen", "--snapshot-screen"), ("review sheets", "--snapshot-review"),
                             ("add a device", "--snapshot-add-device"), ("stream question", "--snapshot-stream"),
                             ("diagnostics", "--snapshot-diagnostics")]:
            if not args.only or args.only in name:
                run(name, [option, str(out)])

    index = json.loads((out / "index.json").read_text(encoding="utf-8")) if (out / "index.json").exists() else {"keys": {}, "pictures": {}}
    english = json.loads(ENGLISH.read_text(encoding="utf-8"))["texts"]
    missing = missing_keys(index, english)
    print(f"{len(index['pictures'])} pictures in {out}; {len(english) - len(missing)} of {len(english)} texts are on one")
    if not args.only:
        areas = {}
        for key in missing:
            areas.setdefault(".".join(key.split(".")[:2]), []).append(key)
        for area, keys in sorted(areas.items(), key=lambda item: -len(item[1])):
            print(f"  no picture: {area} ({len(keys)})")
    if args.write_context:
        context = json.loads(CONTEXT.read_text(encoding="utf-8"))
        print(f"{write_context(index, context)} entries of {CONTEXT.relative_to(ROOT)} changed")
        CONTEXT.write_text(json.dumps(context, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
