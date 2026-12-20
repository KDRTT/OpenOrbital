#!/bin/bash
# Tries scripts/ci/validate-changed-recipes.sh with good and bad files, on your own Mac, with the built binary.
#   swift build --product OpenOrbital && scripts/ci/test-validate-changed-recipes.sh [.build/debug/OpenOrbital]
set -u
cd "$(dirname "$0")/../.."
here=$PWD
checker=${1:-.build/debug/OpenOrbital}
checker=$(cd "$(dirname "$checker")" && pwd)/$(basename "$checker")
fixtures=$here/Tests/Fixtures/recipes
script=$here/scripts/ci/validate-changed-recipes.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# expect <name> <wanted exit code> <files…>: the files are made in a fresh folder by the commands in $setup.
expect() {
  local label=$1 wanted=$2; shift 2
  rm -rf "$work/t"; mkdir -p "$work/t/Recipes/community"/{apps,devices,icons,languages,layouts} "$work/t/Resources/Languages"
  (cd "$work/t" && eval "$setup")
  local code
  (cd "$work/t" && printf '%s\0' "$@" | "$script" "$checker" "$work/t" >"$work/out.txt" 2>&1); code=$?
  if [ "$code" = "$wanted" ]; then echo "ok    $label"; else echo "FAIL  $label (exit $code, wanted $wanted)"; sed 's/^/      /' "$work/out.txt"; failures=$((failures + 1)); fi
}

A=Recipes/community/apps D=Recipes/community/devices I=Recipes/community/icons L=Recipes/community/languages Y=Recipes/community/layouts
setup="cp $fixtures/app-1-robotarm.openorbital-recipe $A/com.example.robotarm-recipe.openorbital-recipe"
expect "good app recipe" 0 $A/com.example.robotarm-recipe.openorbital-recipe
setup="cp $fixtures/device-1-sixkeys.openorbital-recipe $D/com.example.sixkeys.openorbital-recipe"
expect "good device recipe" 0 $D/com.example.sixkeys.openorbital-recipe
setup="cp $fixtures/icons-1-example.openorbital-recipe $I/com.example.cad-icons.openorbital-recipe"
expect "good icon set" 0 $I/com.example.cad-icons.openorbital-recipe
setup="cp $fixtures/language-1-nl-core.openorbital-recipe $L/nl.core.openorbital-recipe"
expect "good language file" 0 $L/nl.core.openorbital-recipe
setup="cp $fixtures/layout-1-example.openorbital-layout $Y/robot-arm.openorbital-layout"
expect "good screen file" 0 $Y/robot-arm.openorbital-layout
setup="true"
expect "nothing to check" 0
setup="echo '{\"format\":\"openorbital.recipe\",\"kind\":\"robot\"}' > $A/x.openorbital-recipe"
expect "refused recipe" 1 $A/x.openorbital-recipe
setup="echo '{\"format\":\"openorbital.layout\",\"version\":1,\"device\":\"spaceMouseEnterprise\",\"blocks\":\"no\"}' > $Y/l.openorbital-layout"
expect "refused screen file" 1 $Y/l.openorbital-layout
setup="cp $fixtures/app-1-robotarm.openorbital-recipe $A/wrong-name.openorbital-recipe"
expect "file name is not the id" 1 $A/wrong-name.openorbital-recipe
setup="cp $fixtures/app-1-robotarm.openorbital-recipe $D/com.example.robotarm-recipe.openorbital-recipe"
expect "app recipe in the devices folder" 1 $D/com.example.robotarm-recipe.openorbital-recipe
setup="ln -s /etc/hosts $A/link.openorbital-recipe"
expect "symbolic link" 1 $A/link.openorbital-recipe
setup="echo x > $A/notes.txt"
expect "other file type" 1 $A/notes.txt
setup="echo x > '$A/Bad Name.openorbital-recipe'"
expect "name with a space and capitals" 1 "$A/Bad Name.openorbital-recipe"
setup="echo x > '$A/--help.openorbital-recipe'"
expect "name that looks like an option" 1 "$A/--help.openorbital-recipe"
setup="sed '/\"license\"/d' $fixtures/app-1-robotarm.openorbital-recipe > $A/com.example.robotarm-recipe.openorbital-recipe"
expect "recipe without a licence" 1 $A/com.example.robotarm-recipe.openorbital-recipe
setup="sed 's/\"license\": *\"MIT\"/\"license\": \"Proprietary\"/' $fixtures/app-1-robotarm.openorbital-recipe > $A/com.example.robotarm-recipe.openorbital-recipe"
expect "recipe with another licence" 1 $A/com.example.robotarm-recipe.openorbital-recipe
setup="true"
expect "file that is not there" 1 $A/gone.openorbital-recipe
review=$here/Tests/Fixtures/release-review
setup="cp $fixtures/app-1-replaces-music.openorbital-recipe $A/com.example.my-music.openorbital-recipe"
expect "recipe that replaces a built-in one (replaces)" 0 $A/com.example.my-music.openorbital-recipe
setup="sed 's/openorbital.music/openorbital.nothing/' $fixtures/app-1-replaces-music.openorbital-recipe > $A/com.example.my-music.openorbital-recipe"
expect "recipe that replaces no built-in one (unknown-replacement)" 1 $A/com.example.my-music.openorbital-recipe
setup="cp $review/app/a38-builtin-app-clash.openorbital-recipe $A/com.example.music2.openorbital-recipe"
expect "recipe that clashes with a built-in one (set-aside)" 1 $A/com.example.music2.openorbital-recipe
setup="cp $review/device/d08-wireless-receiver.openorbital-recipe $D/com.example.sixkeys.openorbital-recipe"
expect "device recipe for a built-in device (set-aside)" 1 $D/com.example.sixkeys.openorbital-recipe
setup="cp $review/app/a36-dup-run.openorbital-recipe $A/com.example.t.openorbital-recipe"
expect "recipe that names a key twice (duplicate-key)" 1 $A/com.example.t.openorbital-recipe
echo
[ $failures -eq 0 ] && echo "all ok" || echo "$failures failed"
exit $failures
