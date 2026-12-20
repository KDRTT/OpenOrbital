# Sourced by the other scripts. After an Xcode update the licence prompt can block `swift` ("You have not agreed to the Xcode
# license agreements"). Accepting it needs an admin password (`sudo xcodebuild -license`) and is the user's to do. Until then we
# fall back to the Command Line Tools, which need no licence and change nothing on the Mac.
CSM_TEST_FLAGS=()
CSM_ALREADY_CLT=0
[ "${DEVELOPER_DIR:-}" = "/Library/Developer/CommandLineTools" ] && CSM_ALREADY_CLT=1
if [ "${DEVELOPER_DIR:-}" = "/Library/Developer/CommandLineTools" ] || ! swift --version >/dev/null 2>&1 || xcodebuild -version 2>&1 | grep -qi "license"; then
  if [ -d /Library/Developer/CommandLineTools ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
    FW=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
    LIB=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
    CSM_TEST_FLAGS=(-Xswiftc "-F$FW" -Xlinker "-F$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB")
    if [ "$CSM_ALREADY_CLT" = "0" ]; then echo "note: using the Command Line Tools (Xcode licence not accepted yet)" >&2; fi
  fi
fi
