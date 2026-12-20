#!/usr/bin/env python3
"""DEV ONLY — puts the Claude commands on SpaceMouse Enterprise function keys 1–6
by editing 3DxWare's private mapping file. The shipped app must never do this:
users assign keys in 3DxWare settings (or 3Dconnexion ships a default layout).

What it does:
  1. quits 3DconnexionHelper (LaunchAgent has KeepAlive=false, so it stays down)
  2. backs up ~/Library/Preferences/com.3dconnexion.mappingsV2.plist
  3. writes a `claude.set` environment into every Navlib profile named PROFILE,
     slots 26–31 (= display keys 1–6) → our commands (cmd 14)
  4. imports it through `defaults` (so cfprefsd sees it) and restarts the helper

The profile only exists after the app has connected once.
Usage: scripts/dev/assign-keys.py [PROFILE]   (default: ClaudeEnterprise)
"""
import copy
import datetime
import os
import plistlib
import subprocess
import sys
import tempfile
import time

PROFILE = sys.argv[1] if len(sys.argv) > 1 else "ClaudeEnterprise"
DOMAIN = "com.3dconnexion.mappingsV2"
PLIST = os.path.expanduser(f"~/Library/Preferences/{DOMAIN}.plist")
SET_ID, SET_LABEL = "claude.set", "Claude"
COMMANDS = [  # keep in sync with ClaudeCommands.all
    ("claude.newchat", "New chat"), ("claude.sidebar", "Sidebar"), ("claude.search", "Search"),
    ("claude.send", "Send"), ("claude.accept", "Accept"), ("claude.stop", "Stop"),
]
FUNCTION_KEY_SLOTS = ["26", "27", "28", "29", "30", "31", "32", "33", "34", "35", "62", "63"]


def run(*args):
    return subprocess.run(args, check=False, capture_output=True, text=True)


def helper_running():
    return run("pgrep", "-f", "3DconnexionHelper.app/Contents/MacOS").returncode == 0


def main():
    run("osascript", "-e", 'quit app "3DconnexionHelper"')
    for _ in range(10):
        if not helper_running():
            break
        time.sleep(1)
    if helper_running():
        sys.exit("3DconnexionHelper is still running — aborting, nothing changed.")

    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup = PLIST.replace(".plist", f".backup-{stamp}.plist")
    subprocess.run(["cp", PLIST, backup], check=True)

    with tempfile.TemporaryDirectory() as tmp:
        exported = os.path.join(tmp, "in.plist")
        subprocess.run(["defaults", "export", DOMAIN, exported], check=True)
        data = plistlib.load(open(exported, "rb"))
        updated = 0
        for profile in data.get("settings", []):
            if profile.get("name") != PROFILE or profile.get("bundleid") != "com.3dconnexion.nlserver":
                continue
            env = copy.deepcopy(profile["mappings"]["3DxNoEnvDefault"])
            for slot, (cid, label) in zip(FUNCTION_KEY_SLOTS, COMMANDS):
                env[slot] = {"cmd": 14, "cmdsetid": SET_ID, "cmdsetlabel": SET_LABEL,
                             "hash": cid, "label": label}
            profile["mappings"][SET_ID] = env
            updated += 1
        if updated:
            out = os.path.join(tmp, "out.plist")
            plistlib.dump(data, open(out, "wb"), fmt=plistlib.FMT_BINARY)
            subprocess.run(["defaults", "import", DOMAIN, out], check=True)

    subprocess.run(["open", "/Applications/3DconnexionHelper.app"], check=True)
    if not updated:
        sys.exit(f"No Navlib profile named {PROFILE!r} yet — run the app once with Claude in front. "
                 f"Nothing changed (backup: {backup}).")
    print(f"Assigned {len(COMMANDS)} commands in {updated} profile(s) named {PROFILE!r}. Backup: {backup}")


if __name__ == "__main__":
    main()
