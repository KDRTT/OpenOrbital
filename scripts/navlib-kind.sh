# Sourced by scripts/build.sh. `navlib_kind BINARY` prints "real", "stub" or "unknown" for the finished binary, from the
# binary itself, never from the environment: every architecture slice is looked at, and only "all real" is "real".
#   real  = the load commands list 3DconnexionNavlib (otool -L) AND the bridge's string says OPENORBITAL_NAVLIB_BRIDGE=real
#   stub  = the string says OPENORBITAL_NAVLIB_BRIDGE=stub (or the framework is not linked and no real string is there)
#   unknown = anything else (the two signs disagree)
# (grep reads to the end, never `grep -q`: that stops at the first match, the writer before it then dies of a broken pipe, and
# under build.sh's `pipefail` a mark that was found would count as missing.)
navlib_kind() {
  local bin="$1" tmp arch file linked mark kind result="real" archs
  tmp="$(mktemp -d)"
  archs="$(lipo -archs "$bin")"
  for arch in $archs; do
    if [ "$(echo "$archs" | wc -w | tr -d ' ')" = "1" ]; then file="$bin"; else lipo "$bin" -thin "$arch" -output "$tmp/$arch"; file="$tmp/$arch"; fi
    linked=0; mark=none
    otool -L "$file" | grep '3DconnexionNavlib' >/dev/null && linked=1
    if strings -a "$file" | grep 'OPENORBITAL_NAVLIB_BRIDGE=stub' >/dev/null; then mark=stub
    elif strings -a "$file" | grep 'OPENORBITAL_NAVLIB_BRIDGE=real' >/dev/null; then mark=real; fi
    if [ "$linked" = 1 ] && [ "$mark" = real ]; then kind=real
    elif [ "$linked" = 0 ] && [ "$mark" = stub ]; then kind=stub
    else kind=unknown; fi
    # One slice that is not real makes the whole binary not real; a stub slice beats an unknown one.
    if [ "$kind" = stub ] || { [ "$kind" = unknown ] && [ "$result" != stub ]; }; then result="$kind"; fi
  done
  rm -rf "$tmp"
  echo "$result"
}
