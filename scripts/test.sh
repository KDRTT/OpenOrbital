#!/bin/bash
# Runs the Swift Testing suite. Must be green before every commit (the pre-commit hook runs it).
# scripts/test.sh --release runs it in the release configuration; it must pass before a release.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
CONFIG=()
if [ "${1:-}" = "--release" ]; then
  # `@testable import` needs the code built with testing enabled, which a plain release build leaves out.
  CONFIG=(-c release -Xswiftc -enable-testing)
fi
# The tests compare English texts: the shared lookup does not follow this Mac's language here (Strings.shared).
# One test target per run, each in its own process, as Swift 6.4 does by itself. Swift 6.3 (GitHub's newest Xcode,
# 26.6) runs them all in one process, and under the Kit tests' load the MCP tests' answers come later than their client
# waits (2026-12-19).
swift build --build-tests ${CONFIG[@]+"${CONFIG[@]}"} ${CSM_TEST_FLAGS[@]+"${CSM_TEST_FLAGS[@]}"}
# The 8 tests of MCPHelperProcessTests (Tests/OpenOrbitalKitTests) run the real helper over pipes; the two environment
# variables that send it to a test socket exist in debug builds only (`#if DEBUG`, Sources/OpenOrbitalMCP/TestHooks.swift),
# so those 8 do not exist in the --release run (the release helper must not hold them: MCPPackageTests checks that).
# In a debug run the helper must be built and present: the suite skips itself when it is missing, so check here and fail loudly.
if [ "${1:-}" != "--release" ]; then
  swift build --product openorbital-mcp ${CSM_TEST_FLAGS[@]+"${CSM_TEST_FLAGS[@]}"}
  if [ ! -x .build/debug/openorbital-mcp ]; then
    echo "error: .build/debug/openorbital-mcp is missing: the 8 MCP helper-process tests would be skipped silently." >&2
    exit 1
  fi
fi
# The MCP tests run one at a time: each starts a server with its own threads and waits up to 5 s for an answer, and on
# GitHub's 3-core runner 105 of them at once starved each other. The helper serves one assistant at a time in use.
for target in OpenOrbitalBridgeTests OpenOrbitalMCPTests OpenOrbitalKitTests; do
  SERIAL=()
  if [ "$target" = OpenOrbitalMCPTests ]; then SERIAL=(--no-parallel); fi
  SKIP=()
  # MCPHelperProcessTests (in the Kit target) start the real helper and wait a few seconds for it. Next to the other
  # ~1500 Kit tests on GitHub's 3-core runner they were starved (44-64 s each, answers too late, 2026-12-20), so they
  # run alone and one at a time, below.
  if [ "$target" = OpenOrbitalKitTests ] && [ "${1:-}" != "--release" ]; then SKIP=(--skip "MCPHelperProcessTests"); fi
  OPENORBITAL_LANGUAGE=en swift test --skip-build --filter "^$target\\." ${SKIP[@]+"${SKIP[@]}"} ${SERIAL[@]+"${SERIAL[@]}"} ${CONFIG[@]+"${CONFIG[@]}"} ${CSM_TEST_FLAGS[@]+"${CSM_TEST_FLAGS[@]}"}
done
if [ "${1:-}" != "--release" ]; then
  OPENORBITAL_LANGUAGE=en swift test --skip-build --filter "MCPHelperProcessTests" --no-parallel ${CSM_TEST_FLAGS[@]+"${CSM_TEST_FLAGS[@]}"}
fi

# Stage C gates (after the Swift tests): no shown text outside the lookup, no logic on shown text, and the gates' own
# tests. The lists in Languages/ may only shrink: after converting a file run
#   scripts/dev/strings-inventory.py --update-allow --allow Languages/not-converted.json --logic-allow Languages/logic-on-text.json
python3 scripts/dev/tests/test_strings_inventory.py >/dev/null 2>&1 || python3 scripts/dev/tests/test_strings_inventory.py
if ! python3 scripts/dev/strings-inventory.py --fail-on-visible --allow Languages/not-converted.json \
     --fail-on-logic-text --logic-allow Languages/logic-on-text.json; then
  echo "" >&2
  echo "Language gate failed: see the lines above. A new shown text must go through tr(\"key\", \"English\") (not a bare literal);" >&2
  echo "a stale entry means a file was converted: run scripts/dev/strings-inventory.py --update-allow --allow Languages/not-converted.json --logic-allow Languages/logic-on-text.json" >&2
  exit 1
fi

# The English text table and the translators' context file must match the code (stage C, step 4). One command regenerates both.
python3 scripts/dev/tests/test_strings_export.py >/dev/null 2>&1 || python3 scripts/dev/tests/test_strings_export.py
if ! python3 scripts/dev/strings-export.py --check; then
  exit 1
fi

# Every shipped language against its own glossary (Languages/<tag>/glossary.md): a word it says to avoid fails.
for glossary in Languages/*/glossary.md; do
  python3 scripts/dev/language-check.py "$(basename "$(dirname "$glossary")")"
done
