# Release: from a clean checkout to a notarised DMG

Everything here is done by the maintainer, on his own Mac, with his own Apple credentials. Nothing in this file
is run by CI. The commands that make a release are `scripts/make-dmg.sh` (builds, signs, packs, notarises, staples)
and the checks below. **A release without notarisation is not a release.**

The steps are in order. A step that fails stops the release: fix it, and start again from a clean checkout.
`<version>` is the number you chose in step 2, `<your team id>` your Apple developer team id.

## 0. Once: what you need

- A **Developer ID Application** certificate in the login keychain (`security find-identity -v -p codesigning` lists it as
  `Developer ID Application: <your name> (<your team id>)`). It is read from the keychain at run time by
  `scripts/make-dmg.sh`. It is in no file of the repository. It shows in every signed DMG, which is public by nature.
- A **notary profile**. Create an app-specific password at https://account.apple.com (Sign-In and Security, App-Specific
  Passwords), then store it in the login keychain. The command asks for the password; it never goes in a file:

  ```
  xcrun notarytool store-credentials openorbital-notary --apple-id <your Apple ID> --team-id <your team id>
  ```
  `NOTARY_PROFILE=<name>` uses another profile name.
- The **3DxWare driver installed** on the build Mac. The release build links the real Navlib bridge; a build made without
  the driver would be a stub, and the build scripts refuse it (step 4).
- A **second Mac** (or a fresh macOS user account) that has never seen the app, for step 8.
- A real SpaceMouse Enterprise for step 3. The Wireless and the CadMouse if you changed anything for them.

## 1. Decide what ships

- [ ] Which parts: the app, the System Settings pane, the helper `openorbital-mcp` (inside the app, `Contents/Helpers`).
  **`scripts/make-dmg.sh` packs the app, the System Settings pane (`OpenOrbital.prefPane`, signed by `scripts/build.sh` with
  the app's identity), a note `Install the System Settings pane.txt`, `LICENSE` and `NOTICE`.** The pane is inside the
  image that is notarised, so notarisation covers it. Decided 2026-12-20: the pane ships.
- [ ] `docs/GOING-PUBLIC.md` is done up to the item "make the repository public".
- [ ] You are on a clean `main`: `git status` shows nothing, and `main` has everything you want to ship.

## 2. A new version number

- **The first public release is 0.9.0**, a public beta: feature-complete, with the file formats, protocols and stored
  identifiers frozen from this version on. **1.0.0 follows after the first round of outside feedback.** (Done 2026-12-20: `Resources/Info.plist` says 0.9.0, build 2; the README Status paragraph, the CHANGELOG section and the fixture are in the same commit.). Every release gets a **new version number**. Never rebuild an old number with different content. Raise
  `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`. The pane's version is stamped from it by
  `scripts/build.sh` (`Resources/Pane-Info.plist` is not edited by hand).
- Semantic versioning: patch = fixes, minor = new features, major = breaking changes. The first public release after
  0.1.0 is 0.9.0 (decided 2026-12-20); 1.0.0 comes after the first outside feedback, with no breaking change to the frozen
  formats.
- Update the Status paragraph of `README.md`: the last released version is now this one, and nothing on the page waits
  under **Unreleased** any more.
- Move the **Unreleased** items of `CHANGELOG.md` under the new version with its date, and keep the "Formats" heading
  (which file formats this version reads and writes).
- **Upgrade fixture.** Add `Tests/Fixtures/upgrade/<version>/` (`defaults.plist`, `expected.json`, `README.md`, and the
  release's files under `Application Support/OpenOrbital/`): what this release stores, so every later build is tested on it
  (`UpgradeFixtureTests`; `everyReleasedVersionHasAFixture` fails until the folder exists, so the tests are red from the
  moment the version is raised until the fixture is added: do both in the same commit). For 0.9.0 that is
  `Tests/Fixtures/upgrade/0.9.0/`. For 0.9.0 it was written by hand from the code (the maintainer's choice, see its README); for later versions capture it in a **fresh macOS user account** with `scripts/dev/capture-upgrade-fixture.py`, which keeps only stored keys and replaces every value and app id
  by a placeholder. Set real non-default values by hand from its output, and read it before you commit.
- Stored names never change: command ids, block kinds, the action set id (`claude.set`), setting keys, the bundle id
  `com.kdrtt.openorbital` and the pane's `com.kdrtt.openorbital.prefpane`. `releasedIdentifiersNeverChange` guards the ids.

## 3. Tests

```
scripts/test.sh             # must be green
scripts/test.sh --release   # the same in the release configuration (-c release -Xswiftc -enable-testing); must be green
```
The release run has 8 tests fewer: the `MCPHelperProcessTests` run the real helper against a test socket, and the variables
that send it there exist in debug builds only (`#if DEBUG`). The debug run fails, not skips, when the helper is not built.
Then try it on the real device, **with and without** the 3DxWare driver running: own screen mode (Claude and Music
screens, keys, the cap, hand-back to 3DxWare on quit), 3DxWare mode, one added recipe from a file through the review sheet,
Export Everything and Import, a language change, "Add a Device…" with a device you may listen to, and (if you changed
anything) the motion stream with `Demos/Excavator`. The list of what only a person can check is in
`docs/history/PLAN-open-platform.md`, "Stage B: what is built and what waits", and in the design documents' "for a person" lists.

## 4. A clean build

```
rm -rf .build build dist
REQUIRE_NOTARIZE=1 scripts/make-dmg.sh
```
Delete `.build` and `build` first: after the driver or `OPENORBITAL_NO_NAVLIB` changed, SwiftPM may have cached an
old evaluation of `Package.swift`. `make-dmg.sh` clears `OPENORBITAL_NO_NAVLIB` and `ALLOW_STUB` itself.

Read the output. It must say:

- `Navlib bridge: real (weak-linked)`. A line that says `STUB` is refused by the script. A stub says "driver not found" on a
  Mac that has the driver.
- The build is universal (`arm64 x86_64`), and the helper is built as a release: it holds no test hooks. The script refuses
  a helper that has them.
- `signed: Developer ID Application: …`, not `-` (ad hoc) and not `Apple Development`.
- `Notarising…`, then `Accepted`, then `The staple and validate action worked!` (twice: `stapler staple`, then
  `stapler validate`), then `accepted … source=Notarized Developer ID`.
- A line `<sha256>  OpenOrbital-<version>.dmg`: the script prints it and writes it to `dist/OpenOrbital-<version>.dmg.sha256`.

`REQUIRE_NOTARIZE=1` makes the script stop and delete the DMG when there is no notary profile or when it is skipped. If
notarisation says `Invalid`, read the reason with
`xcrun notarytool log <submission id> --keychain-profile openorbital-notary`, fix it, and rebuild from a clean `build`.

### What the script signs, and in which order

1. The helper, `Contents/Helpers/openorbital-mcp`, first: universal, **hardened runtime** (`--options runtime`), a **secure
   timestamp** (`--timestamp`, Developer ID only), the identifier `com.kdrtt.openorbital.mcp`, **no entitlements**.
2. The app, `OpenOrbital.app`: hardened runtime, secure timestamp, `Resources/OpenOrbital.entitlements` (library validation off,
   so the 3Dconnexion framework of another team can load; Apple events for Music). Signing the app seals the helper in it.
   There is no `--deep`: each nested piece is signed on purpose, and Apple's notary rejects an unsigned or untimestamped one.
3. The DMG, with the same identity and a secure timestamp (`--timestamp`; not for an ad-hoc or Apple Development signature). Then the notary service checks the **whole** DMG, helper included, and the DMG is stapled.

The helper must be signed by the same team as the app: the app accepts a helper only after it has checked its signature
(`PeerCheck`), so a helper with a different identity would get no answer from the app. That is tested only in step 6.

## 5. Check what came out

```
APP=build/OpenOrbital.app
HELPER=$APP/Contents/Helpers/openorbital-mcp
codesign --verify --deep --strict --verbose=2 "$APP"          # valid on disk, satisfies its Designated Requirement
codesign -dv --verbose=4 "$APP" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|flags|Timestamp'
codesign -dv --verbose=4 "$HELPER" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|flags|Timestamp'
codesign -d --entitlements - "$HELPER"                          # nothing: the helper has no entitlements
lipo -archs "$APP/Contents/MacOS/OpenOrbital" "$HELPER"        # arm64 x86_64 for both
for f in "$APP/Contents/MacOS/OpenOrbital" "$HELPER" build/OpenOrbital.prefPane/Contents/MacOS/OpenOrbital; do
  otool -l "$f" | grep -A2 LC_RPATH | grep path               # only /usr/lib/swift and @loader_path: no Xcode path
done
spctl -a -t exec -vv "$APP"                                      # accepted, source=Notarized Developer ID
xcrun stapler validate dist/OpenOrbital-<version>.dmg
cat dist/OpenOrbital-<version>.dmg.sha256
```
Each of the two `codesign -dv` outputs must show `flags=0x10000(runtime)`, a `Timestamp`, the same `TeamIdentifier` (yours)
and `Authority=Developer ID Application: …`. The helper's `Identifier` is `com.kdrtt.openorbital.mcp`.

Then look for what must not be in a public file:

```
LC_ALL=C /usr/bin/grep -r -l -a -E '/Users/[a-z]|/Volumes/|CloudStorage' "$APP"                          # only the main program (see below)
find "$APP" -type f | grep -i -E '3Dconnexion|navlib\.framework'                                         # must print nothing (never bundled)
```
`scripts/build.sh` also deletes the toolchain's rpath (`/Applications/Xcode.app/…/swift-6.2/macosx`) from the three programs
and refuses a file that holds your home folder **or the checkout's folder**. The one match that is fine is the main program with `/Users/example/`: made-up data of a developer command (see it with
`grep -a -o -E '/Users/[a-z]+' <file>`). `scripts/build.sh` already strips the debug map and refuses an app that holds your home folder, because that path carries your
account name. Use `grep` on the files as above, not `strings`: it leaves the symbol table out, where the debug map is.

## 6. Test the signed build, before it is public

On the build Mac, with the DMG (not the build folder): open it, drag the app to `/Applications`, start it.

- It starts without a warning, and its menu-bar icon appears. About Open Orbital shows the version of step 2.
- Accessibility is asked for once; own screen mode and the hand-back work.
- **The helper:** switch on General, "Let AI assistants help". Start the helper from a terminal as an assistant would
  (`/Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp`, then send the MCP `initialize` line) or add it to an
  assistant (`docs/recipes/mcp.md`), and call `list_devices`. It must answer, not `appUnreachable`. This proves that the
  Developer ID helper and the Developer ID app accept each other.
- `OpenOrbital --version` prints the version and `navlib: real`.
- **The pane:** the pane from the DMG installs and opens on a second Mac (double-click `OpenOrbital.prefPane`, choose who it
  is for, open Open Orbital in System Settings).

## 7. Tag and publish the release

Only after steps 5 and 6, and only after `docs/GOING-PUBLIC.md` says the repository may be public:

1. `git tag -a v<version> -m "Open Orbital <version>"` on the commit you built from. Push `main` and the tag only, never `--all`.
2. The SHA-256 line is in `dist/OpenOrbital-<version>.dmg.sha256` (made by `make-dmg.sh`); keep it for the release page.
3. On GitHub: a release for the tag, the DMG attached, the notes copied from the new `CHANGELOG.md` section **with its
   "Formats" heading**, the checksum, and the "not affiliated with Anthropic, 3Dconnexion or Apple" line. No logo of another
   company. Upload the DMG only after the repository is public and the release page shows the right tag.
4. Check the release in a private window: the DMG downloads, and `spctl -a -t open --context context:primary-signature -v` says
   `accepted`.

### The schemas' addresses

Every schema in `Schemas/` names itself (`$id`) by `https://kdrtt.github.io/OpenOrbital/schemas/<file>`. When the project's
GitHub Pages site goes up, publish each file of `Schemas/` at exactly that address, unchanged (a test,
`SchemaFileTests`, keeps the `$id`s right). The addresses never change after the first release: editors and other tools
fetch a schema by it. A new schema version is a new file, never a new address for an old one.

## 8. Test on a second Mac

On a Mac (or a fresh user account) that has never seen the app, and without Xcode: download the DMG **from the GitHub release**
(so it carries the quarantine flag), open it, drag the app to Applications, start it. macOS must not say "damaged" or "unidentified
developer"; at most the usual "downloaded from the internet" question. Check the same points as in step 6, with and without the
3DxWare driver. If it fails, the release is withdrawn (mark it as a pre-release or delete it), fixed under a **new** version number.

## 9. After the release

- `README.md` and `CHANGELOG.md` say the released version. Open a branch for the next version: **Unreleased** at the top of
  `CHANGELOG.md` again.
- Once the repository is public, open a **test pull request** that adds one recipe file under `Recipes/community/`, and check that
  the `recipes` workflow runs and reports it (`.github/workflows/recipes.yml`); close it without merging.
- Watch the first week of issues. `SECURITY.md` promises an answer in about a week.

## Rules that do not change

- **A new version number for every release.** An old number is never rebuilt with other content.
- **Notarised and stapled**, every time.
- **The bridge is real.** `scripts/build.sh` prints `Navlib bridge: real (weak-linked)`; a stub (made with
  `OPENORBITAL_NO_NAVLIB=1`, for CI and for contributors without the driver) prints `Navlib bridge: STUB` and is refused;
  `OpenOrbital --version` also prints `navlib: real` or `navlib: stub`.
- **Never bundle 3Dconnexion's frameworks.** The Navlib is weak-linked from `/Library/Frameworks`.
- **Credentials stay in the keychain.** The Apple ID, the app-specific password and the certificate are in no file.
- **Delete `.build` after the driver or the variable changed.** It is believed (unverified) that the environment variable is part
  of the cache's key and that the Mac's files are not; a clean build removes the doubt.
