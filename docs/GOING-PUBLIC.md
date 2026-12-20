# Going public: the checklist for the maintainer

Read this before the repository is made public. Every item says **how to check it**. Nothing here is done
for you: the maintainer makes the repository public, by hand, as the last step. The builders changed no GitHub setting,
pushed nothing and contacted nobody.

Commands that only read are marked *(read-only)*. Run them in a clone, not in a folder with unsaved work.
The column "Found" is the result of the checks run on **2026-12-16** over the whole history (`--all`: 341 commits on
61 local branches, one author) and every file of the working tree on branch `stageG/finish`. It quotes file names and
commit hashes only, never the personal data itself.

## What you must decide and do, in this order

**A. Blocks going public (a fix first, then the decisions).**

1. **Build paths in the compiled app: fixed 2026-12-16, nothing to do.** A release build held the full path of four source
   files, with the account name of the Mac it was built on (from `#filePath`). Now only `Sources/OpenOrbitalCore/SourceTree.swift`
   uses it, it is left out of the packaged app, and `scripts/build.sh` strips the
   debug map (another 900 paths) and refuses an app that holds the builder's home folder.
   `docs/RELEASE.md`, step 5, checks the finished app once more.
2. **Decide about the history** (section 1 and 2 below). It holds no path, token, address or personal detail. It does hold:
   the maintainer's first name in the message of commit `d07b0a1` and in a code comment in `Tests/OpenOrbitalKitTests/MediaTests.swift`
   (commits `0f5e916`, `202c5e1`), and 328 of the 341 commits with a `Co-Authored-By` line naming an AI model. Keep the history, rewrite
   those messages (every later hash changes), or publish from a fresh repository with one first commit.
3. **Fill in the two placeholders:** `SECURITY.md` (`<SECURITY CONTACT: …>`) and `CODE_OF_CONDUCT.md` (`<CONDUCT CONTACT: …>`),
   and switch on private vulnerability reporting on GitHub (the issue chooser links to it).
   **Decided 2026-12-20 (done): the security contact is GitHub's private vulnerability reporting (`SECURITY.md` says so); switch it on in the repository settings. Still open: the conduct address.**
4. **Decide what is public:** `Demos/RobotArm/` (96 KB; **decided 2026-12-20 (done): only the Moon Excavator demo ships, the Robot Arm demo is removed**), `docs/mockups/` (13 files, 9.3 MB), and whether `scripts/dev/` stays (section 7).
   Read the design documents once for private remarks (section 7); the search below found none in the files, one pointer to
   private notes (removed) and one scratch path (removed), both in this branch.
5. **Decide the licence question of SpaceLCD** (section 4): GitHub's licence endpoint reports none for it, which means
   "all rights reserved". `CLAUDE.md` already forbids copying its code, and the files that name it say "our own code".
   Decide that this is honest, or remove the mentions.
   **Decided 2026-12-20 (done): reworded; the repository no longer names SpaceLCD (the protocol facts come from our own observation of the device).**
6. **Accept the bundle id** `com.kdrtt.openorbital` in public (section 6). It never changes after release. **Decided 2026-12-20 (done): accepted.**

**B. Prepare the release** (all in [RELEASE.md](RELEASE.md), which is complete for the first release).

7. Decide whether the first release ships the System Settings pane. **Decided 2026-12-20 (done): it ships in the disk image** (`scripts/make-dmg.sh` packs `OpenOrbital.prefPane` and a note beside the app).
   Also decided 2026-12-20: CadMouse Pro Wireless wording "supported, with less testing" confirmed; the release is version 0.9.0, a public beta, with 1.0.0 after the first outside feedback (set at release time); support is GitHub Issues only, plus a community Discord (Discussions are not used; the invite link is still to come).
8. Raise the version (**done 2026-12-20: 0.9.0**; the upgrade fixture `Tests/Fixtures/upgrade/0.9.0/` was written by hand from the code, the maintainer's choice over a capture in a fresh user account), test on the real devices (with and without the
   driver), build with `REQUIRE_NOTARIZE=1 scripts/make-dmg.sh`, check the signatures of the app **and the helper**
   (`Contents/Helpers/openorbital-mcp`), try the signed helper against the signed app, test the DMG on a second Mac.

**C. On GitHub, by hand** (section 8).

9. Create or reuse the repository; set the About text with the "not affiliated" line (no logo); switch **off** every GitHub AI
   feature; switch **on** secret scanning with push protection; branch protection on `main` (require the `tests` and `recipes`
   checks, a pull request, no force push); Actions defaults to read-only, with approval for first-time contributors.
   Add a `CODEOWNERS` file naming yourself for `Resources/`, `Sources/`, `Schemas/`, `scripts/` and `.github/` (not written
   here, because it needs your account name and you may prefer a different split).
10. Push `main` and the tag you want, never `--all`. Make the repository public. Upload the release.

**D. Right after** (section 11): open a test pull request with a good and a bad recipe and see the `recipes` check pass and
fail. **The two workflows have never run on GitHub.** The check's script was tried locally with good and bad files
(`scripts/ci/test-validate-changed-recipes.sh`, 17 cases) and the pinned action hash was compared with the tag
(`git ls-remote` on `actions/checkout`, `v4.2.2`), but the first run on a real runner is the real test.

## 1. History: no local path, token, e-mail address or personal detail

Only what you push is public, so push `main` and the tags you want, never `--all`. Then check what is in the history of what you push.

| Check *(read-only)* | Command | Found |
|---|---|---|
| Local paths | `git log --all -G'/Users/\|/Volumes/\|CloudStorage' --format=%h` | Six commits, all made-up example paths in tests (`/Users/someone`, `/Users/me`, `/Users/a b`): `Tests/OpenOrbitalBridgeTests/BridgeMessageTests.swift`, `Tests/OpenOrbitalKitTests/ProposalTests.swift`, `AssistantSetupTests.swift`, `SnapshotIndexTests.swift`, `StreamServiceTests.swift`, and this file's own command line. None is a real path. |
| Scratch paths | `git grep -n -E 'claude-501\|scratchpad\|/private/(tmp\|var)\|worktrees/'` and the same with `git log --all -G` | `scripts/dev/clientled.m`, `hidkeymap.m`, `hidledmap.m`, `hidmotion.m` write to `/tmp/claude-501/` (501 is the first account's number on any Mac; no name). `docs/history/DESIGN-languages.md` had a scratch file path, removed in this branch (history keeps it, commit `1ae4604`). `Demos/RobotArm/Tests/.../StreamInputTests.swift` uses `/private/tmp/ra-…` (a temporary folder). |
| Tokens and keys | `git log --all -i -E -G'ghp_\|github_pat_\|xox[bp]-\|AKIA[0-9A-Z]{8}\|BEGIN [A-Z ]*PRIVATE KEY' --format=%h` | One hit, `23f11bd`: this file, which quotes the search pattern. No token. |
| App-specific passwords | `git log --all -E -G'[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}' --format=%h --name-only` | Two false hits: `Resources/lucide-icons.json` (icon names) and `docs/history/PLAN-open-platform.md` (a link anchor). |
| E-mail addresses in files | `git log --all -i -E -G'[A-Za-z0-9._-]+@[A-Za-z0-9-]+\.(com\|be\|org\|net\|io\|dev)' --format=%h --name-only` | Test and documentation examples only (`someone@example.com`, `a@example.com`, `SECRET@example.com`, `…@com.app` shortcuts): `Tests/OpenOrbitalKitTests/ProposalTests.swift`, `RecipeReviewTests.swift`, `ReviewSamples.swift`, `BackupTests.swift`, `BackupReviewFixTests.swift`, `LayoutValidatorTests.swift`, `LayoutReviewFixTests.swift`, `Tests/Fixtures/recipes-waiting/layout-1-example.openorbital-layout`, `Sources/OpenOrbitalCore/ReviewModel.swift`, `docs/recipes/screen.md`, `docs/history/DESIGN-stage-B.md`. No real address. |
| E-mail addresses in commits | `git log --all --format='%ae %ce' \| sort -u \| sed 's/.*@//' \| sort \| uniq -c` | One author handle, one GitHub no-reply domain, for all commits. The `Co-Authored-By` lines name AI models with an Anthropic no-reply address: read them and decide that you want them. |
| The maintainer's name in files | `git log --all -i -G'<first name>\|<family name>' --format=%h --name-only` | `LICENSE` and `NOTICE` (`aa24a8f`): the copyright line, on purpose. `Tests/OpenOrbitalKitTests/MediaTests.swift` (`0f5e916`, `202c5e1`): the first name in a comment, since removed from the file, still in history. **New in this check:** the first name was a made-up device name in `Tests/OpenOrbitalKitTests/DeviceEligibilityTests.swift` and `HostServicesTests.swift` (`cf74bdb`); replaced by "Sam" in this branch, still in history. |
| The name in commit messages | `git log --all -i --grep='<first name>' --format=%h` | Commit `d07b0a1`. See section 2. |
| Notes outside the repo | `git log --all -i -G'Obsidian\|ResearchVault\|vault' --format=%h --name-only` | `Resources/lucide-icons.json` (an icon called "vault") and this file. `docs/history/DESIGN-mcp.md` pointed to "the build log": reworded in this branch (history keeps it). `docs/history/PLAN-multi-device.md` and `CLAUDE.md` say the maintainer's notes are outside the repo and name `.claude/local.md`: no path, fine. |
| Binary files | `git ls-files -z \| xargs -0 file --mime \| grep -v -E 'text/\|json\|empty'`, then `strings -a <file> \| grep -i -E '/Users/\|<name>'` for each | 84 binary files (icons, device pictures, mockup PNGs). **No path or name in any of them.** |
| Deleted files that held secrets | `git log --all --diff-filter=A --name-only --format= \| grep -E '\.env\|\.p12\|\.pem\|\.key$\|mobileprovision\|credentials\|local\.md'` | None. |
| Tracked `.claude` files | `git ls-files .claude` | `.claude/settings.json` only: two deny rules for 3DxWare's files and a hook that checks the commit gate is installed. No path, no secret. `.claude/local.md`, `settings.local.json` and `worktrees/` are in `.gitignore`. |
| Sample data | Read every string in `Tests/`, `Demos/` and the docs' examples. Ask: is this something real from my Mac (a chat title, a song, a host name)? | Searched for the maintainer's names, employer-like words, `owner`, "I am", paths and addresses: only the device name above. Not a substitute for reading `Tests/Fixtures/` once. |
| The compiled app | `LC_ALL=C /usr/bin/grep -r -l -a '/Users/' build/OpenOrbital.app` | None since 2026-12-16 (before: source paths and the debug map, with the account name). `strings` does not show the debug map. |

**A later fix does not remove an old line from history.** If anything above is not acceptable, either rewrite the
history before the first push, or publish from a fresh repository with one first commit. After a force-push,
GitHub can serve an old commit by its hash for a while. To be certain, delete the repository on GitHub and create it again.
Note that a fresh start loses the commit history that records stage by stage how the project grew.

## 2. Author name and e-mail (decision to revisit)

- All commits have one author name, a short handle with no space, and one no-reply e-mail address. No personal address
  is in the history. *(Check: `git log --all --format='%an' \| sort -u`: one line.)*
- **Decision to revisit.** `docs/history/PLAN-app-layouts.md` records that the first name in the message of commit
  `d07b0a1` stays **while the repository is private**. When it goes public, decide: keep it, or rewrite that
  one message (this changes every later commit hash). The same goes for the first name in the code comment in
  `MediaTests.swift` and in the test names (section 1).
- Set the e-mail per clone: `git config user.email '<id>+<login>@users.noreply.github.com'`. Tick GitHub's
  "Keep my email addresses private" and "Block command line pushes that expose my email".
- The `NOTICE` and `LICENSE` carry the full name in the copyright line, and `README`/`NOTICE` the GitHub handle: public by intent.

## 3. Trademarks and the "not affiliated" line

Check every place a user can read: *(read-only)*
`git grep -n -i -E 'affiliat' -- README.md NOTICE Resources docs/recipes Sources`

- **Found:** the line is in `README.md` (top), `NOTICE`, `Resources/Info.plist`, `Resources/Pane-Info.plist`, the About window
  (`AboutView.swift`), `Sources/OpenOrbital/AppController.swift`, `OpenOrbitalPane.swift`, the language files, `docs/recipes/README.md`,
  `docs/recipes/device.md`, `docs/recipes/mcp.md`, `SECURITY.md`, `CONTRIBUTING.md`, `Recipes/community/README.md`
  and `docs/REVIEWING-RECIPES.md`.
- Check by hand: the repository description and topics on GitHub, the release notes, the DMG window, the website if
  there is one. They must carry the line too and must not use a logo.
- The app name has no Anthropic or 3Dconnexion name. The `README.md` and recipe docs name "Claude", "SpaceMouse" and
  "Apple Music" only to say what the app works with. Re-read them once with that rule in mind.
- **Found:** no file name with a logo, brand or 3Dconnexion/Anthropic/Apple name (`git ls-files | grep -i -E 'logo|anthropic|3dconnexion|apple'`:
  nothing). Look at the four `Resources/device-*.png` and `Resources/icon/AppIcon-1024.png` once, as pictures.
- `NOTICE` lists the trademarks (Claude, 3Dconnexion, SpaceMouse, Apple Music). Add any other brand a recipe or doc names.

## 4. Third-party licences

- Lucide (ISC) and the Feather-derived icons (MIT): `Resources/Lucide-LICENSE.txt` holds both texts and
  `NOTICE` names them. **Found:** both name ISC and MIT; `NOTICE` says Lucide 1.50.0 and `Resources/lucide-icons.json` says
  `lucide-static 1.50.0`: they agree.
- The 3Dconnexion Navigation Library is **not** bundled. **Found:** `git ls-files | grep -i -E 'navlib|3dx|siapp'` shows only our
  own wrapper (`Sources/TDxNavlib/`, `NavlibKind.swift`, its test and `scripts/navlib-kind.sh`). The headers in the repository
  are ours (`TDxDirectDevice.h`, `TDxLEDControl.h`, `TDxNavlibSession.h`).
- Other projects: `CLAUDE.md` says not to copy code from SpaceLCD, space-elevator or PySpaceMouse. `scripts/dev/lcdtest.c`
  and `lcdframe.m` name SpaceLCD in a comment ("protocol facts … this is our own code"). **Found 2026-12-16:** GitHub's licence
  endpoint reports **no licence** for SpaceLCD, so its code may not be copied (it is not). PySpaceMouse's table is MIT.
  Decide that the comments are honest, or reword them. *(The lookup was a read of public repository metadata.)*
- Swift packages: **Found:** `Package.swift` and `Demos/*/Package.swift` have no `.package(` line: no outside dependency.
- Fonts and pictures: the device pictures are own illustrations (`Resources/device-*.png`). State where each picture
  came from if anyone asks. The mockups are drawn in FigCraft.

## 5. No vendor material, photo or confidential header

- `ConnexionClientCmdExport.h` (marked "company confidential") must not be in the repository or in a diff. **Found:**
  `git log --all -i -G'ConnexionClientCmdExport' --format=%h --name-only` gives three files that only *mention* it:
  `CLAUDE.md` (`aa24a8f`), `CONTRIBUTING.md` (`f8e2af4`) and this file. No copy of the header.
- No 3Dconnexion photo, manual, PDF, driver file or private specification. **Found:** no `.pdf`, `.pkg`, `.dmg`, `.zip` in the
  tree; the only `.h` files are our own (above); no added file in history has a name with `logo`, `photo`, `manual` or `.pdf`.
- `docs/enterprise-keymap.json` and `docs/enterprise-motion.json` hold **your own** measurements. **Done in this branch:** each has a
  `source` field that says so (the app's tests read these files; the new field is ignored by them).
- Device pictures are own illustrations, never 3Dconnexion's images. Look at each file once.

## 6. Bundle identifier and signing identity

- The bundle id is `com.kdrtt.openorbital` (the pane: `com.kdrtt.openorbital.prefpane`, the helper `com.kdrtt.openorbital.mcp`).
  It carries your GitHub handle and **never changes** after release, because macOS files users' settings under it. Decide now that
  you accept it in public.
- The signing identity (`Developer ID Application: <your name> (<team id>)`) is read from the keychain by
  `scripts/make-dmg.sh` at run time. It is not in the repository, and it shows in every signed DMG: that is public by
  nature. **Found:** `git grep -n -E '[A-Z0-9]{10}\)' -- docs scripts Resources` finds no team id. Docs use `<your team id>`.
- The notary profile name `openorbital-notary` in `docs/RELEASE.md` is only a local name. The Apple ID and app-specific password
  are stored by `notarytool store-credentials` in your keychain and never in a file.

## 7. `scripts/dev/`: what should not be advertised to users

`scripts/dev/` is for developers and is never called by the app. Some of it is risky for a user, so the README must not
send users there, and CONTRIBUTING does not. **Found:** `README.md` and `CONTRIBUTING.md` name `scripts/dev/assign-keys.py` only as a
developer shortcut, and send contributors to `OpenOrbital --validate-recipe`, not to the scripts.

| File | Why it is not for users |
|---|---|
| `assign-keys.py` | Edits 3DxWare's private mapping file. The app itself must never do this (`CLAUDE.md`). Backs up first, but still: not for users. |
| `hidled.m`, `hidledmap.m`, `lcdframe.m`, `lcdtest.c`, `clientled.m`, `build-clientled.sh` | Send reports to the device. Rule: try new write commands on a secondary device first. |
| `hidkeymap.m`, `hidmotion.m` | Need 3DconnexionHelper stopped and take the device. |
| `hidlisten.m` | Read-only, safe. It is how a contributor measures a device. Consider documenting it in `docs/recipes/device.md`. |
| `scroll-lab/` | A tuning experiment with a small web server (`server.py`). **Found:** it listens on `127.0.0.1:8777` only, but it is a lab: say so in its first line (the docstring does: "developer tool") before you keep it public. |
| `make-lucide.py`, `lineart.py`, `device_wireless_art.py`, `render_svg.swift`, `strings-*.py`, `language-check.py`, `snapshot-all.py`, `capture-upgrade-fixture.py`, `make-stage-b-text.py` | Generators and checks. Harmless. |

Also decide whether `Demos/RobotArm/` and the large `docs/mockups/` folder should be in the public repository. The design documents
(`docs/DESIGN-*.md`, `docs/PLAN-*.md`) are written as the maintainer's working notes. **Found by search (2026-12-16):** no name of a
person, no employer, no family or private remark, no local path (after the two fixes above). They do say "the maintainer" many
times and record decisions with dates (for example "kept while the repository is private" in `docs/history/PLAN-app-layouts.md`): read once
for tone. Reading is still needed: a search cannot find a remark that names nobody.

## 8. GitHub settings

Do these on the GitHub site, by hand. The builders changed no GitHub setting.

- **Branch protection on `main`:** require a pull request, require the `tests` check (`.github/workflows/tests.yml`) and the
  `recipes` check (`.github/workflows/recipes.yml`) to pass, block force pushes and deletion. Do not allow the check to be bypassed.
- Require a second person's review for changes that touch a device, stored data or a file format (see `CONTRIBUTING.md`).
  Add `CODEOWNERS` (item 9 above).
- **Switch off every GitHub AI feature:** Copilot code review, Copilot coding agent and AI pull-request summaries, code-scanning
  autofix, AI-based secret scanning features, "Models"/AI features of the repository, and any AI app in the installed apps. Do
  not install a GitHub App that sends code to a model. Check Settings > Code security and Settings > Copilot.
  **Found:** nothing in `.github/` uses one (`git grep -n -i -E 'copilot|codeql|autofix' -- .github` finds only the lines that forbid them).
- **Switch on:** private vulnerability reporting (the issue chooser links to it), secret scanning with push protection, and
  Dependabot alerts (there are no dependencies today, so this is quiet).
- Actions: "Read repository contents" as the default token permission; require approval to run workflows from first-time
  contributors; allow only the actions you accept. **Found:** both workflows use `permissions: contents: read`, no secret, the
  trigger `pull_request` (not the variant that runs with secrets for forks), and `actions/checkout` pinned to the full hash of `v4.2.2`.
  The `recipes` check takes its checker and its script from the base branch and reads the pull request's files only as data.
- Issues on. Discussions off (decided 2026-12-20: support is GitHub Issues plus a community Discord). Wiki and Projects off. Put a short description and the "not affiliated" line in
  the repository's About box. No logo of another company.
- Check that `.github/ISSUE_TEMPLATE/config.yml` points to the right repository address (it says `KDRTT/OpenOrbital`; the `origin` remote agrees).
- The templates match the kinds that exist: `app_recipe`, `device_support`, `icons`, `language`, `layout`, `recipe_problem`,
  `bug_report`; the pull request template has a box for each kind.

## 9. Placeholders you must fill in

- `SECURITY.md`: done 2026-12-20 (GitHub's private vulnerability reporting).
- `<DISCORD INVITE>` in `README.md`, `CONTRIBUTING.md` and `.github/ISSUE_TEMPLATE/config.yml`: **Decided 2026-12-20 (done)**: https://discord.gg/8VnjCmJ9xg (permanent invite).
- `CODE_OF_CONDUCT.md`: `<CONDUCT CONTACT: …>`. **Decided 2026-12-20 (done)**: OpenOrbital@icloud.com.
- Read both once more. The status words in `SECURITY.md` ("built, with a test", "built, code only", "designed, not built") were
  checked against the code on 2026-12-16 for everything outside the assistants part (another builder owns that part and
  still uses the word "planned" in two places). A word that is wrong there is worse than no word.

## 10. The first release

Follow [RELEASE.md](RELEASE.md): it now lists every step, including the signing and notarisation of the helper
inside the app, the signature checks, the `strings` check, the test of the signed helper against the signed app, and the
test on a second Mac. A DMG that is signed with the Developer ID and **notarised and stapled**, a tag `vX.Y.Z`, release notes
copied from `CHANGELOG.md` (with a "Formats" heading). Test on the real device first, with and without the 3DxWare driver.
Make the repository public only when you have done all of the above, and upload the release afterwards.

## 11. After going public

- Open the repository in a private window: README, licence, issue templates, the Security tab.
- Open a test issue for each template, and a test pull request that adds a good and a bad recipe in `Recipes/community/`:
  check that the `recipes` check passes and fails as it should. **The workflows were written without a GitHub runner and have
  never run.** What could differ on a real runner: the Swift toolchain of `macos-15`, `swift build` with the stub bridge, the
  log markers (`::stop-commands::`) of the script.
- Watch the first week of issues. The `SECURITY.md` promise is an answer in about a week.
