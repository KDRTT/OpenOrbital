#!/bin/bash
# Builds a universal (arm64 + x86_64) release and assembles build/OpenOrbital.app.
#
# Signing: macOS ties the Accessibility permission to the code signature, and an ad-hoc
# signature changes with every build (the user would have to re-grant it each time).
# So by default this signs with the first "Apple Development" identity in the keychain.
#   SIGN_IDENTITY="Developer ID Application: …"  → release signing (hardened runtime)
#   SIGN_IDENTITY="-"                           → ad-hoc (CI, or no certificate)
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
source scripts/navlib-kind.sh

APP_NAME=OpenOrbital
APP="build/$APP_NAME.app"

if [ -z "${SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning \
    | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi

# The packaged app never looks for files in the repository it was built from, and must not hold that path (SourceTree.swift).
BUNDLED="-Xswiftc -DOPENORBITAL_BUNDLED"

if [ "${DEVELOPER_DIR:-}" = "/Library/Developer/CommandLineTools" ]; then
  # Without Xcode's build system a multi-architecture build is not possible: build each one and join them.
  mkdir -p build/slices
  for arch in arm64 x86_64; do
    swift build $BUNDLED -c release --triple "$arch-apple-macosx"
    cp "$(swift build $BUNDLED -c release --triple "$arch-apple-macosx" --show-bin-path)/$APP_NAME" "build/slices/$APP_NAME-$arch"
  done
  lipo -create "build/slices/$APP_NAME-arm64" "build/slices/$APP_NAME-x86_64" -output "build/slices/$APP_NAME"
  BIN="build/slices/$APP_NAME"
  for arch in arm64 x86_64; do
    cp "$(swift build $BUNDLED -c release --triple "$arch-apple-macosx" --show-bin-path)/libOpenOrbitalPane.dylib" "build/slices/pane-$arch.dylib"
  done
  lipo -create build/slices/pane-arm64.dylib build/slices/pane-x86_64.dylib -output build/slices/pane.dylib
  PANE_BIN="build/slices/pane.dylib"
  for arch in arm64 x86_64; do
    cp "$(swift build $BUNDLED -c release --triple "$arch-apple-macosx" --show-bin-path)/openorbital-mcp" "build/slices/mcp-$arch"
  done
  lipo -create build/slices/mcp-arm64 build/slices/mcp-x86_64 -output build/slices/openorbital-mcp
  MCP_BIN="build/slices/openorbital-mcp"
else
  swift build $BUNDLED -c release --arch arm64 --arch x86_64
  BIN="$(swift build $BUNDLED -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
  PANE_BIN="$(swift build $BUNDLED -c release --arch arm64 --arch x86_64 --show-bin-path)/libOpenOrbitalPane.dylib"
  MCP_BIN="$(swift build $BUNDLED -c release --arch arm64 --arch x86_64 --show-bin-path)/openorbital-mcp"
fi

# What kind of 3DxWare bridge did we build? Read from the finished binary (every slice), never from the environment.
# A release must be real: a stub says "driver not found" on a Mac that has the driver. A stub is refused unless
# ALLOW_STUB=1 (a developer build without the driver: OPENORBITAL_NO_NAVLIB=1 ALLOW_STUB=1 scripts/build.sh).
NAVLIB_KIND="$(navlib_kind "$BIN")"
case "$NAVLIB_KIND" in
  real) echo "Navlib bridge: real (weak-linked)" ;;
  stub)
    echo "Navlib bridge: STUB" >&2
    if [ "${ALLOW_STUB:-0}" != "1" ]; then
      echo "error: this binary has the stub bridge (built with OPENORBITAL_NO_NAVLIB=1). Build again without it, or set ALLOW_STUB=1 for a developer build." >&2
      exit 1
    fi
    echo "warning: ALLOW_STUB=1: 3DxWare mode will not work in this build." >&2 ;;
  *)
    echo "Navlib bridge: UNKNOWN (the load commands and the bridge string disagree)" >&2
    echo "error: can't tell what kind of bridge this binary has; not building the app." >&2
    exit 1 ;;
esac

# The helper's test hooks (two environment variables) exist in debug builds only; a helper that has them is never shipped.
if grep -q OPENORBITAL_MCP_ "$MCP_BIN"; then
  echo "error: the MCP helper holds its test hooks; it was not built as a release. Not building the app." >&2
  exit 1
fi

# Nobody's folder or account name goes out with the app: the debug map (the path of every source and object file) is
# stripped from the copies that ship, and what is left is checked before it is signed. The check reads the raw files:
# `strings` leaves the symbol table out, also with -a. Crash reports are read with the unstripped binaries in .build.
# SwiftPM also leaves an rpath to the toolchain's Swift libraries (/Applications/Xcode.app/.../swift-6.2/macosx) in each
# Mach-O file: it names the builder's Xcode and is of no use on another Mac (the Swift runtime is in the system). Delete it.
ship() {
  cp "$1" "$2"; strip -S "$2" 2>/dev/null
  local rpath
  while IFS= read -r rpath; do
    [ -n "$rpath" ] && install_name_tool -delete_rpath "$rpath" "$2"
  done < <(otool -l "$2" | awk '/cmd LC_RPATH/{r=1} r&&/ path /{print $2; r=0}' | grep -E '/Xcode[^/]*\.app/|/CommandLineTools/|/Toolchains/' | sort -u)
}
# Neither the builder's home folder nor the checkout's folder (which can be elsewhere) may be in a shipped file.
no_home_folder() {
  local found root
  for root in "$HOME" "$PWD"; do
    found="$(LC_ALL=C /usr/bin/grep -r -l -a -F "$root" "$1" || true)"
    if [ -n "$found" ]; then
      echo "error: this holds the builder's home folder or checkout folder $root (a #filePath, or a debug path). Not building the app:" >&2
      echo "$found" >&2
      exit 1
    fi
  done
}

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
ship "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/device-*.png "$APP/Contents/Resources/"
# The built-in icon set (Lucide) and its licence, whole (shown in the About window).
cp Resources/lucide-icons.json Resources/Lucide-LICENSE.txt LICENSE NOTICE "$APP/Contents/Resources/"
# The built-in recipes (three apps, three devices, the CAD icons): RecipeRegistry reads them from Contents/Resources/Recipes.
cp -R Resources/Recipes "$APP/Contents/Resources/"
# The built-in language files (stage C), when the build has any: RecipeRegistry reads Contents/Resources/Languages.
if [ -d Resources/Languages ]; then cp -R Resources/Languages "$APP/Contents/Resources/"; fi
# The ready-made screens (ReadyScreens reads Contents/Resources/Screens) and the shortcuts their keys need in SolidCraft.
cp -R Resources/Screens "$APP/Contents/Resources/"
cp docs/solidcraft-shortcuts.json "$APP/Contents/Resources/Screens/"
# The MCP helper (docs/history/DESIGN-mcp.md, 1.1) and the files it serves: the guides, the schemas and the two examples.
# It reads them from Contents/Resources/MCP and the icon names from Contents/Resources/lucide-icons.json.
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources/MCP/guides" "$APP/Contents/Resources/MCP/schemas" \
  "$APP/Contents/Resources/MCP/examples"
ship "$MCP_BIN" "$APP/Contents/Helpers/openorbital-mcp"
cp docs/recipes/*.md "$APP/Contents/Resources/MCP/guides/"
cp Schemas/*.json "$APP/Contents/Resources/MCP/schemas/"
cp Tests/Fixtures/recipes/app-1-robotarm.openorbital-recipe Tests/Fixtures/recipes/app-2-robotarm.openorbital-recipe Tests/Fixtures/recipes/device-1-sixkeys.openorbital-recipe \
  Tests/Fixtures/recipes/layout-1-example.openorbital-layout Tests/Fixtures/recipes/layout-2-example.openorbital-layout \
  Tests/Fixtures/recipes/icons-1-example.openorbital-recipe \
  Tests/Fixtures/recipes/language-1-nl-core.openorbital-recipe \
  "$APP/Contents/Resources/MCP/examples/"

# The helper is signed first, with its own identifier and no entitlements; signing the app then seals it.
no_home_folder "$APP"
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --identifier com.kdrtt.openorbital.mcp --sign - "$APP/Contents/Helpers/openorbital-mcp"
else
  case "$SIGN_IDENTITY" in "Developer ID"*) TS="--timestamp" ;; *) TS="--timestamp=none" ;; esac
  codesign --force --options runtime $TS --identifier com.kdrtt.openorbital.mcp \
    --sign "$SIGN_IDENTITY" "$APP/Contents/Helpers/openorbital-mcp"
fi

if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP"
else
  # Hardened runtime + entitlement so the 3Dconnexion framework (other team) may load.
  # Notarisation needs a secure timestamp (Developer ID only; Apple Development certificates sign without one).
  case "$SIGN_IDENTITY" in "Developer ID"*) TS="--timestamp" ;; *) TS="--timestamp=none" ;; esac
  codesign --force --options runtime $TS \
    --entitlements Resources/OpenOrbital.entitlements --sign "$SIGN_IDENTITY" "$APP"
fi

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/$APP_NAME")), signed: $SIGN_IDENTITY"

# The System Settings pane: a bundle around the pane library. It runs inside System Settings and only edits settings.
PANE="build/$APP_NAME.prefPane"
rm -rf "$PANE"
mkdir -p "$PANE/Contents/MacOS" "$PANE/Contents/Resources"
ship "$PANE_BIN" "$PANE/Contents/MacOS/$APP_NAME"
install_name_tool -id "@loader_path/$APP_NAME" "$PANE/Contents/MacOS/$APP_NAME" 2>/dev/null || true
cp Resources/Pane-Info.plist "$PANE/Contents/Info.plist"
# The pane takes its version from the app: Resources/Info.plist is the only place to raise it.
for key in CFBundleShortVersionString CFBundleVersion; do
  /usr/libexec/PlistBuddy -c "Set :$key $(/usr/libexec/PlistBuddy -c "Print :$key" Resources/Info.plist)" "$PANE/Contents/Info.plist"
done
cp Resources/AppIcon.icns "$PANE/Contents/Resources/AppIcon.icns"
cp Resources/device-*.png "$PANE/Contents/Resources/"
cp Resources/lucide-icons.json Resources/Lucide-LICENSE.txt NOTICE "$PANE/Contents/Resources/"
cp -R Resources/Recipes "$PANE/Contents/Resources/"
if [ -d Resources/Languages ]; then cp -R Resources/Languages "$PANE/Contents/Resources/"; fi
no_home_folder "$PANE"
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --sign - "$PANE"
else
  case "$SIGN_IDENTITY" in "Developer ID"*) TS="--timestamp" ;; *) TS="--timestamp=none" ;; esac
  codesign --force --options runtime $TS --sign "$SIGN_IDENTITY" "$PANE"
fi
echo "Built $PANE ($(lipo -archs "$PANE/Contents/MacOS/$APP_NAME")), signed: $SIGN_IDENTITY"
