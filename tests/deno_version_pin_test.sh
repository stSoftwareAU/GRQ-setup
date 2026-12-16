#!/bin/bash
# Tests for the Deno version pin (Deno migration phase 0, "freeze").
#
# CI and hosts must install the same exact Deno, read from one file:
# `.deno-version` at the repo root. Every denoland/setup-deno step in the
# workflows and composite actions must take its version from that file
# (`deno-version-file: .deno-version`) instead of a floating
# `deno-version: v2.x` or a hard-coded version, so moving to a new Deno is
# a one-line change.

set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"
PIN_FILE="${REPO_DIR}/.deno-version"

PASS=0
FAIL=0
FAILED_TESTS=()

ok()   { printf '  ok   - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL - %s\n' "$1"; FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); }

# --- .deno-version -----------------------------------------------------------
if [[ -f "$PIN_FILE" ]] \
    && [[ "$(grep -c '' "$PIN_FILE")" -eq 1 ]] \
    && grep -Eqx '2\.9\.[0-9]+' "$PIN_FILE"; then
  ok ".deno-version holds one exact Deno 2.9.x version"
else
  fail ".deno-version holds one exact Deno 2.9.x version"
fi

if git -C "$REPO_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  if git -C "$REPO_DIR" check-ignore -q .deno-version; then
    fail ".deno-version is not git-ignored"
  else
    ok ".deno-version is not git-ignored"
  fi
else
  printf '  skip - not a git checkout\n'
fi

# --- setup-deno steps --------------------------------------------------------
# Workflow files and composite action definitions (bash 3.2 friendly: no
# mapfile; repo paths contain no spaces).
WF_FILES=$(find "${REPO_DIR}/.github" -type f \( -path '*/workflows/*.yml' -o -path '*/workflows/*.yaml' -o -name 'action.yml' -o -name 'action.yaml' \) 2>/dev/null)

# shellcheck disable=SC2086
USES_COUNT=$(cat /dev/null $WF_FILES | grep -cE '^[[:space:]-]*uses:[[:space:]]*denoland/setup-deno@')
# shellcheck disable=SC2086
FILE_COUNT=$(cat /dev/null $WF_FILES | grep -cE '^[[:space:]]*deno-version-file:[[:space:]]*\.deno-version[[:space:]]*$')
# shellcheck disable=SC2086
FLOATING=$(cat /dev/null $WF_FILES | grep -cE '^[[:space:]]*deno-version:')

if (( USES_COUNT > 0 )); then
  ok "at least one denoland/setup-deno step found"
else
  fail "at least one denoland/setup-deno step found"
fi

if (( FILE_COUNT == USES_COUNT )); then
  ok "every setup-deno step uses deno-version-file: .deno-version"
else
  fail "every setup-deno step uses deno-version-file: .deno-version ($FILE_COUNT of $USES_COUNT)"
fi

if (( FLOATING == 0 )); then
  ok "no setup-deno step sets deno-version"
else
  fail "no setup-deno step sets deno-version ($FLOATING found)"
fi

# --- summary -----------------------------------------------------------------
echo
echo "deno_version_pin_test.sh: $PASS passed, $FAIL failed"
if (( FAIL > 0 )); then
  for t in "${FAILED_TESTS[@]}"; do
    echo "  - $t"
  done
  exit 1
fi
exit 0
