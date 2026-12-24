#!/bin/bash
# Tests for .github/workflows/quality.yml (GitHub issue #41).
#
# Part A: quality.yml must match one exact shape that runs ./quality.sh on pull
# requests with the checkout SHA pinned. Part B: quality.sh, run against stub
# tests, must run every tests/*_test.sh and fail when one of them fails.

# SC2016: the mutation fixtures and sed programs are single-quoted on purpose.
# shellcheck disable=SC2016

set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"
QW_WORKFLOW="${REPO_DIR}/.github/workflows/quality.yml"

PASS=0
FAIL=0
FAILED_TESTS=()

ok()   { printf '  ok   - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL - %s\n' "$1"; FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); }

TMP_DIR="$(mktemp -d)" || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$TMP_DIR"' EXIT

# Prints the shape quality.yml must have, given the checkout commit SHA.
expected_shape() {
  cat <<EOF
name: Quality Gate
on:
  pull_request:
    branches: ["*", "milestone/**"]
permissions:
  contents: read
jobs:
  quality:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@$1
        with:
          persist-credentials: false
      - run: ./quality.sh < /dev/null
EOF
}

# Deletes blank lines, full-line comments and trailing blanks, and strips the
# version comment from the actions/checkout line only. Prints the result.
normalise_workflow() {
  sed -e '/^[[:space:]]*$/d' \
      -e '/^[[:space:]]*#/d' \
      -e 's/[[:space:]]*$//' \
      -e 's/^\( *- uses: actions\/checkout@[0-9a-f]\{40\}\) # v[0-9][0-9.]*$/\1/' \
      "$1"
}

# Prints the differences from expected_shape and returns 1 on any difference.
# The whole shape is compared, so anything not recognised is refused (fail closed).
check_quality_workflow() {
  local wf="$1" pin out rc
  if [[ ! -r "$wf" ]]; then
    printf '%s: unreadable workflow file\n' "$wf"
    return 1
  fi
  pin="$(sed -n 's/^ *- uses: actions\/checkout@\([0-9a-f]\{40\}\) # v[0-9][0-9.]*$/\1/p' "$wf")"
  if [[ -z "$pin" ]]; then
    printf 'actions/checkout is not pinned to a 40-character commit SHA with a version comment\n'
    return 1
  fi
  out="$(diff <(expected_shape "$pin") <(normalise_workflow "$wf"))"
  rc=$?
  if (( rc == 0 )); then
    return 0
  fi
  if (( rc == 1 )); then
    printf '%s\n' "$out"
    return 1
  fi
  printf '%s: diff failed (exit %d)\n' "$wf" "$rc"
  return 1
}

# Writes the real workflow to $1 with $2 replaced by $3. Returns 1 when nothing
# was replaced (or the workflow is missing), so a stale fixture cannot pass.
# $3 must not contain "&" (bash 5.2 treats it specially in patsub replacement).
write_mutant() {
  local file="$1" old="$2" new="$3" real mutated
  real="$(cat "$QW_WORKFLOW" 2>/dev/null)"
  if [[ -z "$real" || -z "$old" ]]; then
    return 1
  fi
  mutated=${real/"$old"/$new}
  if [[ "$mutated" == "$real" ]]; then
    return 1
  fi
  printf '%s\n' "$mutated" > "$file"
}

# Mutates the real workflow and asserts check_quality_workflow returns 1 and
# prints $fragment, so each refusal is shown to be for the stated reason.
MUT_N=0
mutation_case() {
  local label="$1" old="$2" new="$3" fragment="$4" file out rc
  MUT_N=$((MUT_N + 1))
  file="${TMP_DIR}/mutant-${MUT_N}.yml"
  if ! write_mutant "$file" "$old" "$new"; then
    fail "$label (replacement not applied: text unchanged or workflow missing)"
    return 0
  fi
  out="$(check_quality_workflow "$file")"
  rc=$?
  if (( rc == 1 )) && [[ "$out" == *"$fragment"* ]]; then
    ok "$label"
  else
    fail "$label (expected return 1 mentioning: $fragment; got return $rc)"
    if [[ -n "$out" ]]; then
      printf '%s\n' "$out" | sed 's/^/        /'
    fi
  fi
}

# Asserts check_quality_workflow accepts the file with no output.
accept_case() {
  local label="$1" file="$2" out rc
  out="$(check_quality_workflow "$file")"
  rc=$?
  if (( rc == 0 )) && [[ -z "$out" ]]; then
    ok "$label"
  else
    fail "$label (return $rc)"
    if [[ -n "$out" ]]; then
      printf '%s\n' "$out" | sed 's/^/        /'
    fi
  fi
}

# --- Part A: the workflow contract -------------------------------------------
# Read from the workflow, so a version bump needs no edit here.
REAL_SHA="$(sed -n 's/^ *- uses: actions\/checkout@\([0-9a-f]\{40\}\) # v[0-9][0-9.]*$/\1/p' "$QW_WORKFLOW" 2>/dev/null)"
REAL_PIN="$(sed -n 's/^ *- uses: actions\/checkout@\([0-9a-f]\{40\} # v[0-9][0-9.]*\)$/\1/p' "$QW_WORKFLOW" 2>/dev/null)"

if out="$(check_quality_workflow "$QW_WORKFLOW")"; then
  ok "real quality.yml has the pinned gate shape"
else
  fail "real quality.yml has the pinned gate shape"
  printf '%s\n' "$out" | sed 's/^/        /'
fi

# Accepted variants: another SHA with another version comment, and extra
# comment and blank lines.
if write_mutant "${TMP_DIR}/accept-other-sha.yml" "$REAL_PIN" \
    "0123456789abcdef0123456789abcdef01234567 # v99.0.0"; then
  accept_case "accepts another 40-hex checkout SHA with another version comment" \
    "${TMP_DIR}/accept-other-sha.yml"
else
  fail "accepts another 40-hex checkout SHA with another version comment (replacement not applied)"
fi

if write_mutant "${TMP_DIR}/accept-comments.yml" '# Runs the repository' \
    $'# A note the check ignores.\n\n\n# Runs the repository'; then
  accept_case "accepts an extra comment line and blank lines" "${TMP_DIR}/accept-comments.yml"
else
  fail "accepts an extra comment line and blank lines (replacement not applied)"
fi

# Refused mutations of the real workflow.
mutation_case "run command replaced by bash -n quality.sh" \
  './quality.sh < /dev/null' 'bash -n quality.sh' 'run: bash -n quality.sh'
mutation_case "run command followed by || true" \
  './quality.sh < /dev/null' './quality.sh < /dev/null || true' '|| true'
mutation_case "run command drops < /dev/null" \
  ' < /dev/null' '' '- run: ./quality.sh < /dev/null'
mutation_case "run step commented out" \
  '- run: ./quality.sh < /dev/null' '# - run: ./quality.sh < /dev/null' '- run: ./quality.sh < /dev/null'
mutation_case "run re-wrapped as run: | with exit 0 after the gate" \
  '- run: ./quality.sh < /dev/null' $'- run: |\n          ./quality.sh < /dev/null\n          exit 0' 'exit 0'
mutation_case "continue-on-error: true added to the run step" \
  '- run: ./quality.sh < /dev/null' $'- run: ./quality.sh < /dev/null\n        continue-on-error: true' \
  'continue-on-error: true'
mutation_case "if: false added to the job" \
  '    runs-on: ubuntu-latest' $'    if: false\n    runs-on: ubuntu-latest' 'if: false'
mutation_case "persist-credentials line removed" \
  $'          persist-credentials: false\n' '' 'persist-credentials: false'
mutation_case "persist-credentials set to true" \
  'persist-credentials: false' 'persist-credentials: true' 'persist-credentials: true'
mutation_case "milestone/** removed from pull_request branches" \
  ', "milestone/**"' '' '"milestone/**"'
mutation_case "paths-ignore: [tests/**] added under pull_request" \
  'branches: ["*", "milestone/**"]' $'branches: ["*", "milestone/**"]\n    paths-ignore: ["tests/**"]' \
  'paths-ignore: ["tests/**"]'
mutation_case "pull_request trigger changed to workflow_dispatch" \
  '  pull_request:' '  workflow_dispatch:' 'workflow_dispatch:'
mutation_case "permissions contents: read changed to contents: write" \
  'contents: read' 'contents: write' 'contents: write'
mutation_case "actions/checkout pinned to tag v7 instead of a SHA" \
  "$REAL_SHA" 'v7' 'actions/checkout is not pinned to a 40-character commit SHA with a version comment'
mutation_case "actions/checkout SHA shortened by one character" \
  "$REAL_SHA" "${REAL_SHA:0:39}" 'actions/checkout is not pinned to a 40-character commit SHA with a version comment'

# A nonexistent path is refused with the unreadable message.
MISSING="${TMP_DIR}/does-not-exist.yml"
out="$(check_quality_workflow "$MISSING")"
rc=$?
if (( rc == 1 )) && [[ "$out" == "${MISSING}: unreadable workflow file" ]]; then
  ok "refuses a nonexistent workflow path"
else
  fail "refuses a nonexistent workflow path (return $rc)"
fi

# --- Part B: the gate that the workflow runs ---------------------------------
GATE_DIR="${TMP_DIR}/gate"
GATE_BIN="${TMP_DIR}/bin"
GATE_LOG="${TMP_DIR}/gate.log"
mkdir -p "${GATE_DIR}/tests" "$GATE_BIN"
cp "${REPO_DIR}/quality.sh" "${GATE_DIR}/quality.sh"
# Stub linters so the result does not depend on the host.
printf '#!/bin/bash\nexit 0\n' > "${GATE_BIN}/shellcheck"
printf '#!/bin/bash\nexit 0\n' > "${GATE_BIN}/markdownlint-cli2"
chmod 755 "${GATE_BIN}/shellcheck" "${GATE_BIN}/markdownlint-cli2"

# One stub per real test. Each logs its own name and fails only when named by
# FAIL_TEST. The stubs never run the real tests, so nothing recurses.
REAL_TESTS=()
for t in "${REPO_DIR}"/tests/*_test.sh; do
  [[ -f "$t" ]] || continue
  name="${t##*/}"
  REAL_TESTS+=("$name")
  cat > "${GATE_DIR}/tests/${name}" <<'EOF'
#!/bin/bash
name="${0##*/}"
printf '%s\n' "$name" >> "$GATE_LOG"
if [[ "$name" == "${FAIL_TEST:-}" ]]; then
  exit 1
fi
exit 0
EOF
done

# Runs the gate copy with FAIL_TEST set to $1 (empty for none) and a fresh log.
# Sets GATE_OUT and GATE_RC.
run_gate() {
  rm -f "$GATE_LOG"
  GATE_OUT="$(PATH="${GATE_BIN}:${PATH}" FAIL_TEST="$1" GATE_LOG="$GATE_LOG" bash "${GATE_DIR}/quality.sh" < /dev/null 2>&1)"
  GATE_RC=$?
}

if (( ${#REAL_TESTS[@]} == 0 )); then
  fail "found tests/*_test.sh files to gate"
else
  run_gate ""
  if (( GATE_RC == 0 )); then
    ok "gate exits 0 when every stub test passes"
  else
    fail "gate exits 0 when every stub test passes (return $GATE_RC)"
    printf '%s\n' "$GATE_OUT" | sed 's/^/        /'
  fi

  EXPECTED_LIST="$(printf '%s\n' "${REAL_TESTS[@]}" | sort)"
  ACTUAL_LIST="$(sort "$GATE_LOG" 2>/dev/null)"
  MISSING_LIST=""
  for name in "${REAL_TESTS[@]}"; do
    if ! grep -Fxq -- "$name" "$GATE_LOG" 2>/dev/null; then
      MISSING_LIST="${MISSING_LIST} ${name}"
    fi
  done
  if [[ "$ACTUAL_LIST" == "$EXPECTED_LIST" ]]; then
    ok "gate runs every tests/*_test.sh exactly once"
  else
    fail "gate runs every tests/*_test.sh exactly once (not run:${MISSING_LIST:- none})"
  fi

  for name in "${REAL_TESTS[@]}"; do
    run_gate "$name"
    if (( GATE_RC == 1 )) && [[ "$GATE_OUT" == *"FAIL: ${name}"* ]]; then
      ok "gate fails when ${name} fails"
    else
      fail "gate fails when ${name} fails (return $GATE_RC)"
      printf '%s\n' "$GATE_OUT" | sed 's/^/        /'
    fi
  done
fi

# --- summary -----------------------------------------------------------------
echo
echo "quality_workflow_test.sh: $PASS passed, $FAIL failed"
if (( FAIL > 0 )); then
  for t in "${FAILED_TESTS[@]}"; do
    echo "  - $t"
  done
  exit 1
fi
exit 0
