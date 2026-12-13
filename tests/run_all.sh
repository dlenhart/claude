#!/usr/bin/env bash
# Lints the repo's skills and agents strictly and runs every test suite. Runs them all even when
# one fails, so a single run shows every failure.
#
# Usage: bash tests/run_all.sh

set -uo pipefail

repository_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
failed_checks=()

run_check() {
  local name="$1"
  shift
  printf '=== %s\n' "$name"
  if "$@"; then return; fi
  failed_checks+=("$name")
}

cd "$repository_directory" || exit 2
run_check "lint (strict)" python3 lint_skills.py --strict
run_check "linter tests" python3 tests/test_lint_skills.py
run_check "install tests" bash tests/test_install.sh
run_check "statusline tests" bash tests/test_statusline.sh

if (( ${#failed_checks[@]} == 0 )); then
  printf '\nAll checks passed.\n'
  exit 0
fi
printf '\nFAILED: %s\n' "${failed_checks[@]}" >&2
exit 1
