#!/bin/bash
# The script part of the `recipes` check (.github/workflows/recipes.yml). It also runs on your own Mac:
#
#   git -C <checkout> diff -z --name-only --diff-filter=ACMR <base>...HEAD -- Recipes/community Resources/Languages \
#     | scripts/ci/validate-changed-recipes.sh <path of the OpenOrbital binary> <checkout>
#
# Standard input: the changed file names, separated by NUL bytes, relative to <checkout>.
# What it does, for every name:
#   1. the NAME is untrusted: it must match a fixed pattern (below) before anything else happens to it, so no name
#      can reach a shell, an option list or the workflow log as a command;
#   2. the file must be a regular file, never a symbolic link;
#   3. the app's own validator runs on it (`OpenOrbital --validate-recipe`, one file at a time, in an empty
#      environment: no settings, no device, no network), and holds it against the recipes that come with the app (the
#      checker's own `Resources/Recipes` and `Resources/Languages`, from the base branch): a clash the app would set
#      aside is refused (`set-aside`);
#   4. the folder and the file name must match what the validator found (kind, and id for a recipe);
#   5. a recipe (not a screen file) names an author and a licence from a short list.
# It reads the files as data. It never runs them, never builds from them and never writes anything but its own output.
# Exit 0: all files fine (or none to check). Exit 1: a file is refused or misplaced. Exit 2: usage or checker problem.
# The validator says a file is VALID. A person still decides whether it is GOOD (CONTRIBUTING.md, "What a reviewer checks").
set -u
LC_ALL=C
export LC_ALL

[ $# -eq 2 ] || { echo "usage: validate-changed-recipes.sh <OpenOrbital binary> <checkout> < names-separated-by-NUL" >&2; exit 2; }
checker=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
root=$2
[ -x "$checker" ] || { echo "the checker is not an executable file" >&2; exit 2; }
[ -d "$root" ] || { echo "no checkout folder" >&2; exit 2; }

# Anything a workflow log could read as a command starts with "::". The validator's lines carry text from the file, so
# they are printed between stop-commands markers with a random token.
# Not `tr -dc ... < /dev/urandom | head -c`: on a CI runner the endless tr never learns that head has gone and hangs the job.
token=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
say() { printf '%s\n' "$1"; }
quiet() { say "::stop-commands::$token"; "$@"; say "::$token::"; }

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

# Where a file may live, and what it may be called (lower case letters, digits, dots, hyphens: never a space, a quote,
# a dollar, a backtick, a colon or a leading hyphen).
name='[a-z0-9][a-z0-9.-]{0,120}'
status=0
count=0

fail() { printf '::error::%s\n' "$1"; status=1; }

# The expected kind of a folder: prints it, or nothing.
kind_for() {
  case "$1" in
    Recipes/community/apps/*) echo app ;;
    Recipes/community/devices/*) echo device ;;
    Recipes/community/icons/*) echo icons ;;
    Recipes/community/languages/*) echo language ;;
    Recipes/community/layouts/*) echo layout ;;
    Resources/Languages/*) echo language ;;
  esac
}

while IFS= read -r -d '' file; do
  safe=$(printf '%s' "$file" | LC_ALL=C tr -c 'A-Za-z0-9._/-' '?' | cut -c1-120)
  case "$file" in
    "" | Recipes/community/README.md) continue ;;
  esac
  if ! printf '%s' "$file" | LC_ALL=C grep -q -E "^(Recipes/community/(apps|devices|icons|languages)/${name}\.openorbital-recipe|Recipes/community/layouts/${name}\.openorbital-layout|Resources/Languages/${name}\.openorbital-recipe)\$"; then
    fail "Not an allowed place or name: ${safe}. Recipes go in Recipes/community/{apps,devices,icons,languages}/<name>.openorbital-recipe, screen files in Recipes/community/layouts/<name>.openorbital-layout. The name uses a-z, 0-9, dots and hyphens."
    continue
  fi
  full="$root/$file"
  if [ -L "$full" ] || [ ! -f "$full" ]; then
    fail "Not a regular file (a link, a folder or a missing file): ${safe}"
    continue
  fi
  count=$((count + 1))
  out=$(cd "$root" && env -i PATH=/usr/bin:/bin HOME="$home" "$checker" --validate-recipe "$file" 2>&1)
  code=$?
  quiet say "$out"
  if [ "$code" -ne 0 ]; then
    fail "The validator refused ${safe} (exit ${code}). Its message is in the log above."
    continue
  fi
  expected=$(kind_for "$file")
  found=$(printf '%s\n' "$out" | sed -n '1s/^.*: ok (kind \([a-z]*\)[,)].*$/\1/p')
  if [ "$found" != "$expected" ]; then
    fail "${safe} is a '${found}' file but lies in a folder for '${expected}' files."
    continue
  fi
  if [ "$expected" != layout ]; then
    id=$(printf '%s\n' "$out" | sed -n '1s/^.*, id \([^,)]*\)[,)].*$/\1/p')
    want=$id
    [ "$expected" = language ] && want=${id#lang.}
    if [ "$(basename "$file" .openorbital-recipe)" != "$want" ]; then
      fail "${safe}: the file name must be the recipe id (for a language file: the id without 'lang.'), here '${want}.openorbital-recipe'."
    fi
    # A reviewed recipe names its author and a licence that fits the repository (Recipes/community/README.md). The file
    # was already read by the validator, so it is valid JSON here; python only reads two fields and prints them.
    fields=$(/usr/bin/python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(str(d.get("license","")).strip()); print(str(d.get("author","")).strip())' "$full" 2>/dev/null)
    licence=$(printf '%s\n' "$fields" | sed -n 1p)
    author=$(printf '%s\n' "$fields" | sed -n 2p)
    case "$licence" in
      MIT | ISC | CC0-1.0 | Apache-2.0 | BSD-2-Clause | BSD-3-Clause) ;;
      *) fail "${safe}: the field \"license\" must be one of MIT, ISC, CC0-1.0, Apache-2.0, BSD-2-Clause, BSD-3-Clause (MIT unless your work is built on someone else's free work)." ;;
    esac
    [ -n "$author" ] || fail "${safe}: the field \"author\" is empty. Write the name or handle you want to be known by."
  fi
done

[ "$count" -gt 0 ] && echo "Checked ${count} file(s)." || echo "No recipe, screen or language file to check."
exit $status
