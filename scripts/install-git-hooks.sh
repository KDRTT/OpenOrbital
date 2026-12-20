#!/bin/bash
# Uses the repo's hooks in scripts/git-hooks (the pre-commit gate). Run once per clone.
cd "$(dirname "$0")/.." && git config core.hooksPath scripts/git-hooks
