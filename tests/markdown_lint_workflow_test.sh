#!/bin/bash
# Tests for the workflow hardening in .github/workflows (GitHub issue #36).
#
# check_strict_mode: a multi-line run: block must open with
# "set -euo pipefail" so that a failing command stops the step. A single-line
# run: and a literal run: | block with one command are accepted. A folded
# run: >, a plain or quoted value continued on deeper lines, and a multi-line
# block without the strict line are refused. A flow-style run: is refused
# because it cannot be checked (fail closed). An empty defaults: run: key whose
# first body line is shell: or working-directory: is not a step and is accepted.
#
# check_markdown_lint: markdown-lint.yml must give every actions/checkout step
# persist-credentials: false, must trigger pull_request on milestone branches,
# and must install markdownlint-cli2 at an exact version. GitHub's "*" does not
# match "/", so "*" alone skips milestone/<slug> branches (see the filter
# pattern cheat sheet in the workflow syntax documentation).
#
# Both checkers print one finding per line and return 1 if there is any,
# otherwise 0. Mutation fixtures and small standalone fixtures are written into
# a mktemp directory, so each rule is shown to accept what it should and refuse
# what it should.

# SC2016: the workflow fixtures and the awk programs are deliberately
# single-quoted, so `$` must not expand.
# shellcheck disable=SC2016

set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"
MD_WORKFLOW="${REPO_DIR}/.github/workflows/markdown-lint.yml"

PASS=0
FAIL=0
FAILED_TESTS=()

ok()   { printf '  ok   - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL - %s\n' "$1"; FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); }

# awk program behind check_strict_mode. POSIX awk only (no gawk extensions, no
# interval expressions, so it also runs on BSD awk). Quote characters come from
# sprintf, so the program never needs a single quote of its own.
CHECK_STRICT_AWK='
BEGIN {
  SQ = sprintf("%c", 39)
  DQ = sprintf("%c", 34)
  KEY_RE = "^ *(- +)*[" DQ SQ "]?run[" DQ SQ "]? *:( |$)"
  FLOW_RE = "[{,] *[" DQ SQ "]?run[" DQ SQ "]? *:"
  STRICT = "set -euo pipefail"
  in_body = 0
}

function indent_of(s,   t) {
  t = s
  sub(/[^[:space:]].*$/, "", t)
  return length(t)
}

function trim(s) {
  sub(/^[[:space:]]+/, "", s)
  sub(/[[:space:]]+$/, "", s)
  return s
}

function starts(s, p) {
  return substr(s, 1, length(p)) == p
}

function report(ln, msg) {
  printf("line %d: %s\n", ln, msg)
}

# Ends the body of the open run: key and decides whether it is a finding.
function end_body() {
  in_body = 0
  if (value_kind == "empty" && (starts(any_first, "shell:") || starts(any_first, "working-directory:"))) {
    return
  }
  if (n >= 2 && !(value_kind == "block" && first == STRICT)) {
    report(run_line, "multi-line run: does not open with set -euo pipefail")
  }
}

{
  line = $0
  sub(/\r$/, "", line)
  blank = (trim(line) == "")
  if (in_body) {
    if (blank || indent_of(line) > col) {
      if (!blank) {
        t = trim(line)
        if (any_first == "") any_first = t
        if (!starts(t, "#")) {
          n++
          if (n == 1) first = t
        }
      }
      next
    }
    end_body()
  }
  if (blank) next
  if (line ~ KEY_RE) {
    match(line, /^ *(- +)*/)
    col = RLENGTH
    match(line, KEY_RE)
    rest = trim(substr(line, RSTART + RLENGTH))
    run_line = NR
    any_first = ""
    first = ""
    n = 0
    if (rest ~ /^\|[-+0-9]*( +#.*)?$/) {
      value_kind = "block"
    } else if (rest ~ /^>[-+0-9]*( +#.*)?$/) {
      value_kind = "folded"
    } else if (rest == "") {
      value_kind = "empty"
    } else {
      value_kind = "plain"
      n = 1
    }
    in_body = 1
  } else if (line ~ FLOW_RE) {
    report(NR, "flow-style run: cannot be checked")
  }
}

END {
  if (in_body) end_body()
}
'

# awk program behind check_markdown_lint (markdown-lint.yml only). Same POSIX
# constraints as CHECK_STRICT_AWK.
CHECK_MARKDOWN_AWK='
BEGIN {
  SQ = sprintf("%c", 39)
  DQ = sprintf("%c", 34)
  CO_RE = "uses: *[" DQ SQ "]?actions/checkout@"
  PERSIST_RE = "^ *(- +)?persist-credentials: false *$"
  BRANCHES = "    branches: [" DQ "*" DQ ", " DQ "milestone/**" DQ "]"
  step_active = 0
  checkouts = 0
  prev_pr = 0
  pr_seen = 0
  pr_bad = 0
  npm_lines = 0
}

function indent_of(s,   t) {
  t = s
  sub(/[^[:space:]].*$/, "", t)
  return length(t)
}

function trim(s) {
  sub(/^[[:space:]]+/, "", s)
  sub(/[[:space:]]+$/, "", s)
  return s
}

function starts(s, p) {
  return substr(s, 1, length(p)) == p
}

# Ends the open step. A step that uses actions/checkout must carry
# persist-credentials: false within the same step.
function close_step() {
  if (has_co && !has_persist) {
    printf("line %d: checkout persists credentials\n", co_line)
  }
  step_active = 0
}

{
  line = $0
  sub(/\r$/, "", line)
  if (prev_pr) {
    if (line != BRANCHES) pr_bad++
    prev_pr = 0
  }
  if (line == "  pull_request:") {
    pr_seen = 1
    prev_pr = 1
  }
  t = trim(line)
  if (t == "" || starts(t, "#")) next
  if (line ~ /np[mx]/) {
    npm_lines++
    if (line !~ /^ *run: npm install -g markdownlint-cli2@[0-9]+\.[0-9]+\.[0-9]+$/) {
      printf("line %d: npm install is not pinned to an exact version\n", NR)
    }
  }
  ind = indent_of(line)
  is_dash = (line ~ /^ *- /)
  if (step_active && ((is_dash && ind == step_indent) || ind < step_indent)) close_step()
  if (!step_active && is_dash) {
    step_active = 1
    step_indent = ind
    has_co = 0
    has_persist = 0
  }
  if (step_active) {
    if (!has_co && line ~ CO_RE) {
      has_co = 1
      co_line = NR
      checkouts++
    }
    if (line ~ PERSIST_RE) has_persist = 1
  }
}

END {
  if (prev_pr) pr_bad++
  if (step_active) close_step()
  if (checkouts == 0) print "no checkout step found"
  if (!pr_seen || pr_bad > 0) print "pull_request filter does not cover milestone branches"
  if (npm_lines == 0) print "no pinned markdownlint-cli2 install found"
}
'

# Prints one finding per line and returns 1 if there is any, 0 otherwise.
# Findings carry the workflow line number (line <N>: ...).
check_strict_mode() {
  local wf="$1" findings rc
  if [[ ! -r "$wf" ]]; then
    printf '%s: unreadable workflow file\n' "$wf"
    return 1
  fi
  findings="$(awk "$CHECK_STRICT_AWK" "$wf" < /dev/null)"
  rc=$?
  if [[ -n "$findings" ]]; then
    printf '%s\n' "$findings"
  fi
  if (( rc != 0 )); then
    printf '%s: awk parser failed (exit %d)\n' "$wf" "$rc"
    return 1
  fi
  if [[ -n "$findings" ]]; then
    return 1
  fi
  return 0
}

# Same return convention as check_strict_mode, for markdown-lint.yml only.
check_markdown_lint() {
  local wf="$1" findings rc
  if [[ ! -r "$wf" ]]; then
    printf '%s: unreadable workflow file\n' "$wf"
    return 1
  fi
  findings="$(awk "$CHECK_MARKDOWN_AWK" "$wf" < /dev/null)"
  rc=$?
  if [[ -n "$findings" ]]; then
    printf '%s\n' "$findings"
  fi
  if (( rc != 0 )); then
    printf '%s: awk parser failed (exit %d)\n' "$wf" "$rc"
    return 1
  fi
  if [[ -n "$findings" ]]; then
    return 1
  fi
  return 0
}

# --- real workflows ----------------------------------------------------------
WF_TOTAL=0
for wf in "${REPO_DIR}"/.github/workflows/*.yml "${REPO_DIR}"/.github/workflows/*.yaml; do
  [[ -f "$wf" ]] || continue
  WF_TOTAL=$((WF_TOTAL + 1))
  if out="$(check_strict_mode "$wf")"; then
    ok "strict mode clean: ${wf##*/}"
  else
    fail "strict mode clean: ${wf##*/}"
    printf '%s\n' "$out" | sed 's/^/        /'
  fi
done

if (( WF_TOTAL > 0 )); then
  ok "at least one workflow file found"
else
  fail "at least one workflow file found"
fi

if out="$(check_markdown_lint "$MD_WORKFLOW")"; then
  ok "markdown-lint.yml passes the markdown lint checks"
else
  fail "markdown-lint.yml passes the markdown lint checks"
  printf '%s\n' "$out" | sed 's/^/        /'
fi

# --- mutation fixtures -------------------------------------------------------
TMP_DIR="$(mktemp -d)" || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$TMP_DIR"' EXIT
MUT_N=0

# Replaces one string in the real markdown-lint.yml text, runs the checker on
# the result and asserts return 1 with exactly one finding, equal to $expected
# once any "line <N>: " prefix is stripped. $old is matched literally. $new must
# not contain "&" (bash 5.2 treats it specially in patsub replacement).
mutation_case() {
  local label="$1" checker="$2" old="$3" new="$4" expected="$5"
  local real mutated file out rc count stripped
  real="$(cat "$MD_WORKFLOW")"
  mutated=${real/"$old"/$new}
  if [[ "$mutated" == "$real" ]]; then
    fail "$label (the replacement did not change the workflow text)"
    return 0
  fi
  MUT_N=$((MUT_N + 1))
  file="${TMP_DIR}/mutant-${MUT_N}.yml"
  printf '%s\n' "$mutated" > "$file"
  out="$("$checker" "$file")"
  rc=$?
  if [[ -z "$out" ]]; then
    count=0
  else
    count="$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
  fi
  stripped="$(printf '%s\n' "$out" | sed 's/^line [0-9][0-9]*: //')"
  if (( rc == 1 )) && [[ "$count" == 1 ]] && [[ "$stripped" == "$expected" ]]; then
    ok "$label"
  else
    fail "$label (expected one finding: $expected; return $rc, $count finding(s))"
    if [[ -n "$out" ]]; then
      printf '%s\n' "$out" | sed 's/^/        /'
    fi
  fi
}

MSG_STRICT="multi-line run: does not open with set -euo pipefail"
MSG_PERSIST="checkout persists credentials"
MSG_MILESTONE="pull_request filter does not cover milestone branches"
MSG_NPM="npm install is not pinned to an exact version"

# Read from the workflow, so a version bump needs no edit here.
MD_SPEC="$(sed -n 's/^ *run: npm install -g \(markdownlint-cli2@[0-9.]*\)$/\1/p' "$MD_WORKFLOW")"
if [[ ! "$MD_SPEC" =~ ^markdownlint-cli2@[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  fail "one exact markdownlint-cli2 install found in the workflow (got: '$MD_SPEC')"
fi
MD_VERSION="${MD_SPEC#*@}"

mutation_case "strict: set -euo pipefail line removed" check_strict_mode \
  $'          set -euo pipefail\n' '' "$MSG_STRICT"
mutation_case "strict: line replaced by set -e" check_strict_mode \
  'set -euo pipefail' 'set -e' "$MSG_STRICT"
mutation_case "strict: line replaced by a comment" check_strict_mode \
  'set -euo pipefail' '# set -euo pipefail' "$MSG_STRICT"
mutation_case "strict: run: | changed to run: > on detect step" check_strict_mode \
  'run: |' 'run: >' "$MSG_STRICT"
mutation_case "persist-credentials line removed" check_markdown_lint \
  $'          persist-credentials: false\n' '' "$MSG_PERSIST"
mutation_case "persist-credentials set to true" check_markdown_lint \
  'persist-credentials: false' 'persist-credentials: true' "$MSG_PERSIST"
mutation_case "persist-credentials commented out" check_markdown_lint \
  'persist-credentials: false' '# persist-credentials: false' "$MSG_PERSIST"
mutation_case "milestone pattern removed" check_markdown_lint \
  ', "milestone/**"' '' "$MSG_MILESTONE"
mutation_case "milestone pattern changed to release/**" check_markdown_lint \
  '"milestone/**"' '"release/**"' "$MSG_MILESTONE"
mutation_case "markdownlint-cli2 version removed from install" check_markdown_lint \
  "$MD_SPEC" 'markdownlint-cli2' "$MSG_NPM"
mutation_case "markdownlint-cli2@latest" check_markdown_lint \
  "$MD_SPEC" 'markdownlint-cli2@latest' "$MSG_NPM"
mutation_case "markdownlint-cli2 caret range" check_markdown_lint \
  "$MD_SPEC" "markdownlint-cli2@^${MD_VERSION}" "$MSG_NPM"
mutation_case "install split over a continuation line in a run: | block" check_markdown_lint \
  "run: npm install -g ${MD_SPEC}" \
  $'run: |\n          npm install -g\n            '"$MD_SPEC" "$MSG_NPM"
mutation_case "second unpinned npm install step added" check_markdown_lint \
  '      - name: Run markdownlint-cli2' \
  $'      - name: Install extra tool\n        run: npm install -g other-tool\n      - name: Run markdownlint-cli2' "$MSG_NPM"
mutation_case "checkout step missing" check_markdown_lint \
  'uses: actions/checkout@' 'uses: actions/cache@' "no checkout step found"
mutation_case "pull_request trigger missing" check_markdown_lint \
  $'  pull_request:\n' $'  pull_request_target:\n' "$MSG_MILESTONE"
mutation_case "markdownlint-cli2 install missing" check_markdown_lint \
  "npm install -g ${MD_SPEC}" 'true' "no pinned markdownlint-cli2 install found"

# --- standalone fixtures for check_strict_mode -------------------------------
cat > "${TMP_DIR}/refuse-plain-continued.yml" <<'EOF'
steps:
  - run: foo
      bar
EOF
cat > "${TMP_DIR}/refuse-quoted-key-two-commands.yml" <<'EOF'
steps:
  - "run": |
      echo a
      echo b
EOF
cat > "${TMP_DIR}/refuse-dash-line-block.yml" <<'EOF'
jobs:
  build:
    steps:
      - run: |
          echo a
          echo b
EOF
cat > "${TMP_DIR}/refuse-flow-style.yml" <<'EOF'
steps:
  - { run: "a" }
EOF
cat > "${TMP_DIR}/accept-single-line.yml" <<'EOF'
steps:
  - run: echo hi
EOF
cat > "${TMP_DIR}/accept-single-command-block.yml" <<'EOF'
steps:
  - run: |
      echo a
EOF
cat > "${TMP_DIR}/accept-comment-and-blank-before-strict.yml" <<'EOF'
steps:
  - run: |
      # a comment before the strict line

      set -euo pipefail
      echo a
EOF
cat > "${TMP_DIR}/accept-strip-block-strict-first.yml" <<'EOF'
steps:
  - run: |-
      set -euo pipefail
      echo a
EOF
cat > "${TMP_DIR}/accept-defaults-run.yml" <<'EOF'
defaults:
  run:
    shell: bash
    working-directory: x
EOF

# Expects check_strict_mode to accept the fixture with no output.
accept_fixture() {
  local label="$1" file="$2" out rc
  out="$(check_strict_mode "$file")"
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

# Expects check_strict_mode to refuse the fixture with exactly the expected
# output line.
refuse_fixture() {
  local label="$1" file="$2" expected="$3" out rc
  out="$(check_strict_mode "$file")"
  rc=$?
  if (( rc == 1 )) && [[ "$out" == "$expected" ]]; then
    ok "$label"
  else
    fail "$label (expected: $expected; return $rc)"
    if [[ -n "$out" ]]; then
      printf '%s\n' "$out" | sed 's/^/        /'
    fi
  fi
}

refuse_fixture "refuses a plain run: continued on a deeper line" \
  "${TMP_DIR}/refuse-plain-continued.yml" \
  "line 2: multi-line run: does not open with set -euo pipefail"
refuse_fixture "refuses a quoted \"run\": | block with two commands and no strict line" \
  "${TMP_DIR}/refuse-quoted-key-two-commands.yml" \
  "line 2: multi-line run: does not open with set -euo pipefail"
refuse_fixture "refuses a - run: | dash-line block with two commands and no strict line" \
  "${TMP_DIR}/refuse-dash-line-block.yml" \
  "line 4: multi-line run: does not open with set -euo pipefail"
refuse_fixture "refuses flow-style - { run: \"a\" }" \
  "${TMP_DIR}/refuse-flow-style.yml" \
  "line 2: flow-style run: cannot be checked"

accept_fixture "accepts a single-line run:" "${TMP_DIR}/accept-single-line.yml"
accept_fixture "accepts a single-command run: | block" "${TMP_DIR}/accept-single-command-block.yml"
accept_fixture "accepts a comment and blank line before the strict line" \
  "${TMP_DIR}/accept-comment-and-blank-before-strict.yml"
accept_fixture "accepts run: |- with the strict line first" "${TMP_DIR}/accept-strip-block-strict-first.yml"
accept_fixture "accepts defaults: run: with shell: and working-directory:" \
  "${TMP_DIR}/accept-defaults-run.yml"

# --- unreadable paths --------------------------------------------------------
MISSING="${TMP_DIR}/does-not-exist.yml"
out="$(check_strict_mode "$MISSING")"
rc=$?
if (( rc == 1 )) && [[ "$out" == "${MISSING}: unreadable workflow file" ]]; then
  ok "check_strict_mode refuses a nonexistent path"
else
  fail "check_strict_mode refuses a nonexistent path (return $rc)"
fi

out="$(check_markdown_lint "$MISSING")"
rc=$?
if (( rc == 1 )) && [[ "$out" == "${MISSING}: unreadable workflow file" ]]; then
  ok "check_markdown_lint refuses a nonexistent path"
else
  fail "check_markdown_lint refuses a nonexistent path (return $rc)"
fi

# --- summary -----------------------------------------------------------------
echo
echo "markdown_lint_workflow_test.sh: $PASS passed, $FAIL failed"
if (( FAIL > 0 )); then
  for t in "${FAILED_TESTS[@]}"; do
    echo "  - $t"
  done
  exit 1
fi
exit 0
