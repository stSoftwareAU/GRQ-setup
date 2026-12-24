#!/bin/bash
# Tests for the workflow hardening in .github/workflows (GitHub issues #36, #40).
#
# check_strict_mode (#36): a multi-line run: block must open with
# "set -euo pipefail" so that a failing command stops the step. A single-line
# run: and a literal run: | block with one command are accepted. A folded
# run: >, a plain or quoted value continued on deeper lines, and a multi-line
# block without the strict line are refused. A flow-style run: is refused
# because it cannot be checked (fail closed). An empty defaults: run: key whose
# first body line is shell: or working-directory: is not a step and is accepted.
#
# check_hardening (#40): rules that hold for every workflow file.
#   a. every actions/checkout step sets persist-credentials: false;
#   b. the pull_request trigger covers milestone branches. GitHub's "*" does not
#      match "/", so "*" alone skips milestone/<slug> branches. Having no
#      branches line at all is accepted (gitleaks.yml relies on that). Any other
#      key in the pull_request block is refused unless it is a one-line types list;
#   c. every uses: value is pinned to a 40-character commit SHA, or is a local ./path;
#   d. every image: key, and container: with a value on the same line, is pinned
#      to a sha256 digest;
#   e. SEMGREP_APP_TOKEN is not passed to semgrep ci --config. With that token
#      set, `semgrep ci --config` prints an error, scans nothing and still exits 0.
#
# check_markdown_lint (#36): markdown-lint.yml installs markdownlint-cli2 at an
# exact version. The other markdown-lint.yml rules are in check_hardening.
#
# Every checker prints one finding per line and returns 1 if there is any,
# otherwise 0. Mutation fixtures and small standalone fixtures are written into
# a mktemp directory, so each rule is shown to accept what it should and refuse
# what it should. Pins (action SHAs, the Semgrep image and digest) are read from
# the workflows with sed, so a bump needs no edit here.

# SC2016: the workflow fixtures and the awk programs are deliberately
# single-quoted, so `$` must not expand.
# shellcheck disable=SC2016

set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"
MD_WORKFLOW="${REPO_DIR}/.github/workflows/markdown-lint.yml"
DR_WORKFLOW="${REPO_DIR}/.github/workflows/dependency-review.yml"
SG_WORKFLOW="${REPO_DIR}/.github/workflows/semgrep.yml"
SC_WORKFLOW="${REPO_DIR}/.github/workflows/shellcheck.yml"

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

# awk program behind check_markdown_lint: the npm install pin in markdown-lint.yml.
# Same POSIX constraints as CHECK_STRICT_AWK.
CHECK_MARKDOWN_AWK='
BEGIN {
  npm_lines = 0
}

function trim(s) {
  sub(/^[[:space:]]+/, "", s)
  sub(/[[:space:]]+$/, "", s)
  return s
}

function starts(s, p) {
  return substr(s, 1, length(p)) == p
}

{
  line = $0
  sub(/\r$/, "", line)
  t = trim(line)
  if (t == "" || starts(t, "#")) next
  if (line ~ /np[mx]/) {
    npm_lines++
    if (line !~ /^ *run: npm install -g markdownlint-cli2@[0-9]+\.[0-9]+\.[0-9]+$/) {
      printf("line %d: npm install is not pinned to an exact version\n", NR)
    }
  }
}

END {
  if (npm_lines == 0) print "no pinned markdownlint-cli2 install found"
}
'

# awk program behind check_hardening: the rules that hold for every workflow.
# Same POSIX constraints as CHECK_STRICT_AWK. Quote characters come from
# sprintf, and the program has no apostrophes anywhere, comments included.
CHECK_HARDENING_AWK='
BEGIN {
  SQ = sprintf("%c", 39)
  DQ = sprintf("%c", 34)
  CO_RE = "uses[" DQ SQ "]? *: *[" DQ SQ "]?actions/checkout@"
  PERSIST_RE = "^ *(- +)?persist-credentials: false( +#.*)? *$"
  BRANCHES = "    branches: [" DQ "*" DQ ", " DQ "milestone/**" DQ "]"
  USES_KEY_RE = "^ *(- +)*[" DQ SQ "]?uses[" DQ SQ "]? *:( |$)"
  USES_FLOW_RE = "[{,] *[" DQ SQ "]?uses[" DQ SQ "]? *:"
  IMAGE_KEY_RE = "^ *(- +)*[" DQ SQ "]?image[" DQ SQ "]? *:( |$)"
  IMAGE_FLOW_RE = "[{,] *[" DQ SQ "]?image[" DQ SQ "]? *:"
  CONTAINER_KEY_RE = "^ *(- +)*[" DQ SQ "]?container[" DQ SQ "]? *:( |$)"
  ACTION_MSG = "action is not pinned to a 40-character commit SHA"
  IMAGE_MSG = "container image is not pinned to a sha256 digest"
  step_active = 0
  checkouts = 0
  pr_seen = 0
  pr_block = 0
  pr_skip = -1
  milestone_done = 0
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

# Prints the milestone finding once per file, with no line prefix.
function milestone() {
  if (!milestone_done) {
    print "pull_request filter does not cover milestone branches"
    milestone_done = 1
  }
}

# Drops a trailing " # comment" and surrounding blanks.
function strip_comment(v) {
  if (match(v, / +#/)) v = substr(v, 1, RSTART - 1)
  return trim(v)
}

# A uses: value is a local ./path, or owner/repo[/path]@ followed by exactly
# 40 lower-case hex characters.
function pinned_action(v,   ref, at, name, sha) {
  ref = strip_comment(v)
  if (starts(ref, "./")) return (index(ref, " ") == 0)
  at = index(ref, "@")
  if (at == 0) return 0
  name = substr(ref, 1, at - 1)
  sha = substr(ref, at + 1)
  if (name !~ /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.-]+)*$/) return 0
  return (length(sha) == 40 && sha ~ /^[0-9a-f]+$/)
}

# An image value is name[:tag]@sha256: followed by exactly 64 lower-case hex.
function pinned_image(v,   ref, at, name, dg) {
  ref = strip_comment(v)
  at = index(ref, "@")
  if (at == 0) return 0
  name = substr(ref, 1, at - 1)
  dg = substr(ref, at + 1)
  if (name !~ /^[A-Za-z0-9._-]+(\/[A-Za-z0-9._-]+)*(:[A-Za-z0-9._-]+)?$/) return 0
  if (!starts(dg, "sha256:")) return 0
  dg = substr(dg, 8)
  return (length(dg) == 64 && dg ~ /^[0-9a-f]+$/)
}

# Ends the open step. A step that uses actions/checkout must carry
# persist-credentials: false within the same step.
function close_step() {
  if (has_co && !has_persist) {
    printf("line %d: checkout persists credentials\n", co_line)
  }
  step_active = 0
}

# Checks one line of the pull_request block (indented deeper than 2 spaces).
# A flagged branches key suppresses its deeper child lines, so a block list
# yields one finding, not one per item.
function check_pr_line(line, ind) {
  if (pr_skip >= 0 && ind > pr_skip) return
  pr_skip = -1
  if (line == BRANCHES) return
  if (line ~ /^    types: \[.*\]$/) return
  if (index(line, "branches") > 0) {
    milestone()
    pr_skip = ind
    return
  }
  report(NR, "pull_request setting cannot be checked")
}

{
  line = $0
  sub(/\r$/, "", line)
  t = trim(line)
  if (t == "" || starts(t, "#")) next
  ind = indent_of(line)

  if (pr_block) {
    if (ind <= 2) {
      pr_block = 0
    } else {
      check_pr_line(line, ind)
    }
  }
  if (line == "  pull_request:") {
    pr_seen = 1
    pr_block = 1
    pr_skip = -1
  }

  if (index(line, "SEMGREP_APP_TOKEN") > 0) {
    report(NR, "SEMGREP_APP_TOKEN is passed to semgrep ci --config")
  }

  # Checkout rule: a step that uses actions/checkout must set persist-credentials:
  # false inside that step. A step ends at the next list item at its own indent,
  # or at any line indented less than it.
  is_dash = (line ~ /^ *- /)
  if (step_active && ((is_dash && ind == step_indent) || ind < step_indent)) close_step()
  if (!step_active && is_dash) {
    step_active = 1
    step_indent = ind
    has_co = 0
    has_persist = 0
  }
  if (step_active) {
    if (!has_co && tolower(line) ~ CO_RE) {
      has_co = 1
      co_line = NR
      checkouts++
    }
    if (line ~ PERSIST_RE) has_persist = 1
  }

  # uses: every key, block or flow style, must be pinned or local.
  if (match(line, USES_KEY_RE)) {
    if (!pinned_action(trim(substr(line, RSTART + RLENGTH)))) report(NR, ACTION_MSG)
  } else if (match(line, USES_FLOW_RE)) {
    v = substr(line, RSTART + RLENGTH)
    sub(/[,}].*$/, "", v)
    if (!pinned_action(trim(v))) report(NR, ACTION_MSG)
  }

  # image: every key, and container: with a value on the same line.
  if (line ~ IMAGE_FLOW_RE) {
    report(NR, IMAGE_MSG)
  } else if (match(line, IMAGE_KEY_RE)) {
    if (!pinned_image(trim(substr(line, RSTART + RLENGTH)))) report(NR, IMAGE_MSG)
  } else if (match(line, CONTAINER_KEY_RE)) {
    v = trim(substr(line, RSTART + RLENGTH))
    if (starts(v, "{")) {
      report(NR, IMAGE_MSG)
    } else if (v != "" && !starts(v, "#") && !pinned_image(v)) {
      report(NR, IMAGE_MSG)
    }
  }
}

END {
  if (step_active) close_step()
  if (checkouts == 0) print "no checkout step found"
  if (!pr_seen) milestone()
}
'

# Runs one awk checker program over a workflow file. Prints one finding per
# line and returns 1 if there is any, 0 otherwise. Findings carry the workflow
# line number (line <N>: ...) where a line is known.
run_checker() {
  local prog="$1" wf="$2" findings rc
  if [[ ! -r "$wf" ]]; then
    printf '%s: unreadable workflow file\n' "$wf"
    return 1
  fi
  findings="$(awk "$prog" "$wf" < /dev/null)"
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

check_strict_mode() { run_checker "$CHECK_STRICT_AWK" "$1"; }
check_markdown_lint() { run_checker "$CHECK_MARKDOWN_AWK" "$1"; }
check_hardening() { run_checker "$CHECK_HARDENING_AWK" "$1"; }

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
  if out="$(check_hardening "$wf")"; then
    ok "hardening clean: ${wf##*/}"
  else
    fail "hardening clean: ${wf##*/}"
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

# Replaces one string in a workflow's text (markdown-lint.yml unless a sixth
# argument names another), runs the checker on the result and asserts return 1
# with exactly one finding, equal to $expected once any "line <N>: " prefix is
# stripped. $old is matched literally and must be non-empty. $new must not
# contain "&" (bash 5.2 treats it specially in patsub replacement).
mutation_case() {
  local label="$1" checker="$2" old="$3" new="$4" expected="$5"
  local src="${6:-$MD_WORKFLOW}"
  local real mutated file out rc count stripped
  if [[ -z "$old" ]]; then
    fail "$label (the source text is empty, so it was not found)"
    return 0
  fi
  real="$(cat "$src")"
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

# Fails, and returns 1, when a value read from a workflow is not a lower-case
# hex string of the given length (for example when the pin is absent).
require_hex() {
  if [[ ${#2} -eq $3 && "$2" =~ ^[0-9a-f]+$ ]]; then
    return 0
  fi
  fail "$1 (not found in the workflow; got: '$2')"
  return 1
}

# Fails, and returns 1, when a value read from a workflow is empty.
require_text() {
  if [[ -n "$2" ]]; then
    return 0
  fi
  fail "$1 (not found in the workflow)"
  return 1
}

MSG_STRICT="multi-line run: does not open with set -euo pipefail"
MSG_PERSIST="checkout persists credentials"
MSG_MILESTONE="pull_request filter does not cover milestone branches"
MSG_NPM="npm install is not pinned to an exact version"
MSG_ACTION="action is not pinned to a 40-character commit SHA"
MSG_IMAGE="container image is not pinned to a sha256 digest"
MSG_TOKEN="SEMGREP_APP_TOKEN is passed to semgrep ci --config"
MSG_OTHER_PR="pull_request setting cannot be checked"

# Read from the workflows, so a version or digest bump needs no edit here.
MD_SPEC="$(sed -n 's/^ *run: npm install -g \(markdownlint-cli2@[0-9.]*\)$/\1/p' "$MD_WORKFLOW")"
if [[ ! "$MD_SPEC" =~ ^markdownlint-cli2@[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  fail "one exact markdownlint-cli2 install found in the workflow (got: '$MD_SPEC')"
fi
MD_VERSION="${MD_SPEC#*@}"

DR_CHECKOUT_SHA="$(sed -n 's/^ *- uses: actions\/checkout@\([0-9a-f]*\).*$/\1/p' "$DR_WORKFLOW")"
DR_ACTION_SHA="$(sed -n 's/^ *- uses: actions\/dependency-review-action@\([0-9a-f]*\).*$/\1/p' "$DR_WORKFLOW")"
SG_IMAGE_REF="$(sed -n 's/^ *image: \([^ ]*\).*$/\1/p' "$SG_WORKFLOW")"
SG_DIGEST="$(sed -n 's/^ *image: [^ ]*@sha256:\([0-9a-f]*\).*$/\1/p' "$SG_WORKFLOW")"

mutation_case "strict: set -euo pipefail line removed" check_strict_mode \
  $'          set -euo pipefail\n' '' "$MSG_STRICT"
mutation_case "strict: line replaced by set -e" check_strict_mode \
  'set -euo pipefail' 'set -e' "$MSG_STRICT"
mutation_case "strict: line replaced by a comment" check_strict_mode \
  'set -euo pipefail' '# set -euo pipefail' "$MSG_STRICT"
mutation_case "strict: run: | changed to run: > on detect step" check_strict_mode \
  'run: |' 'run: >' "$MSG_STRICT"
mutation_case "persist-credentials line removed" check_hardening \
  $'          persist-credentials: false\n' '' "$MSG_PERSIST"
mutation_case "persist-credentials set to true" check_hardening \
  'persist-credentials: false' 'persist-credentials: true' "$MSG_PERSIST"
mutation_case "persist-credentials commented out" check_hardening \
  'persist-credentials: false' '# persist-credentials: false' "$MSG_PERSIST"
mutation_case "milestone pattern removed" check_hardening \
  ', "milestone/**"' '' "$MSG_MILESTONE"
mutation_case "milestone pattern changed to release/**" check_hardening \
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
mutation_case "checkout step missing" check_hardening \
  'uses: actions/checkout@' 'uses: actions/cache@' "no checkout step found"
mutation_case "pull_request trigger missing" check_hardening \
  $'  pull_request:\n' $'  pull_request_target:\n' "$MSG_MILESTONE"
mutation_case "markdownlint-cli2 install missing" check_markdown_lint \
  "npm install -g ${MD_SPEC}" 'true' "no pinned markdownlint-cli2 install found"

# Milestone and persist-credentials rules on each of the other workflows.
for wf_path in "$DR_WORKFLOW" "$SG_WORKFLOW" "$SC_WORKFLOW"; do
  wf_name="${wf_path##*/}"
  mutation_case "$wf_name: milestone pattern removed" check_hardening \
    ', "milestone/**"' '' "$MSG_MILESTONE" "$wf_path"
  mutation_case "$wf_name: persist-credentials line removed" check_hardening \
    $'          persist-credentials: false\n' '' "$MSG_PERSIST" "$wf_path"
done

# dependency-review.yml: pins, quoting and line layout of uses: values.
if require_hex "dependency-review.yml checkout SHA is 40 lower-case hex" "$DR_CHECKOUT_SHA" 40; then
  mutation_case "dependency-review: checkout SHA replaced by v4" check_hardening \
    "$DR_CHECKOUT_SHA" 'v4' "$MSG_ACTION" "$DR_WORKFLOW"
  mutation_case "dependency-review: checkout SHA shortened by one character" check_hardening \
    "$DR_CHECKOUT_SHA" "${DR_CHECKOUT_SHA:0:39}" "$MSG_ACTION" "$DR_WORKFLOW"
  mutation_case "dependency-review: checkout SHA lengthened by one character" check_hardening \
    "$DR_CHECKOUT_SHA" "${DR_CHECKOUT_SHA}0" "$MSG_ACTION" "$DR_WORKFLOW"
  mutation_case "dependency-review: checkout ref value quoted" check_hardening \
    "uses: actions/checkout@${DR_CHECKOUT_SHA}" "uses: \"actions/checkout@${DR_CHECKOUT_SHA}\"" \
    "$MSG_ACTION" "$DR_WORKFLOW"
fi
if require_hex "dependency-review.yml dependency-review-action SHA is 40 lower-case hex" "$DR_ACTION_SHA" 40; then
  mutation_case "dependency-review: dependency-review-action SHA replaced by v4" check_hardening \
    "$DR_ACTION_SHA" 'v4' "$MSG_ACTION" "$DR_WORKFLOW"
  mutation_case "dependency-review: dependency-review-action uses: value moved to the next line" check_hardening \
    "uses: actions/dependency-review-action@${DR_ACTION_SHA}" \
    $'uses:\n          actions/dependency-review-action@'"${DR_ACTION_SHA}" "$MSG_ACTION" "$DR_WORKFLOW"
fi

# dependency-review.yml: the branch filter shapes that must be refused.
mutation_case "dependency-review: branches as a block list with only *" check_hardening \
  'branches: ["*", "milestone/**"]' $'branches:\n      - "*"' "$MSG_MILESTONE" "$DR_WORKFLOW"
mutation_case "dependency-review: branches-ignore on milestone/** instead of branches" check_hardening \
  'branches: ["*", "milestone/**"]' 'branches-ignore: ["milestone/**"]' "$MSG_MILESTONE" "$DR_WORKFLOW"
mutation_case "dependency-review: paths filter added to pull_request" check_hardening \
  '    branches: ["*", "milestone/**"]' $'    branches: ["*", "milestone/**"]\n    paths: ["lib/**"]' \
  "$MSG_OTHER_PR" "$DR_WORKFLOW"

# semgrep.yml: the image pin, the container shorthand and the Semgrep token.
if require_text "semgrep.yml image reference" "$SG_IMAGE_REF"; then
  mutation_case "semgrep: bare image name with no tag or digest" check_hardening \
    "image: ${SG_IMAGE_REF}" 'image: semgrep/semgrep' "$MSG_IMAGE" "$SG_WORKFLOW"
  mutation_case "semgrep: container shorthand with an unpinned image" check_hardening \
    '    container:' $'    container: semgrep/semgrep\n    other:' "$MSG_IMAGE" "$SG_WORKFLOW"
  if require_hex "semgrep.yml image digest is 64 lower-case hex" "$SG_DIGEST" 64; then
    mutation_case "semgrep: digest removed leaving the tag" check_hardening \
      "@sha256:${SG_DIGEST}" '' "$MSG_IMAGE" "$SG_WORKFLOW"
    mutation_case "semgrep: digest shortened by one character" check_hardening \
      "$SG_DIGEST" "${SG_DIGEST:0:63}" "$MSG_IMAGE" "$SG_WORKFLOW"
  fi
fi
mutation_case "semgrep: SEMGREP_APP_TOKEN added back to the semgrep step" check_hardening \
  '      - run: semgrep ci --config p/default' \
  $'      - run: semgrep ci --config p/default\n        env:\n          SEMGREP_APP_TOKEN: ${{ secrets.SEMGREP_APP_TOKEN }}' \
  "$MSG_TOKEN" "$SG_WORKFLOW"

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

# --- standalone fixtures for check_hardening ---------------------------------
# Every fixture carries a pull_request trigger and a checkout step, so the
# probed line is the only one that can be refused. The persist-credentials
# refusal flags the checkout step itself.
FX_SHA="0123456789abcdef0123456789abcdef01234567"
FX_DIGEST="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

cat > "${TMP_DIR}/accept-no-branches-filter.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
EOF
cat > "${TMP_DIR}/accept-local-action.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - uses: ./.github/actions/x
EOF
cat > "${TMP_DIR}/accept-pinned-trailing-comment.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - uses: actions/cache@${FX_SHA} # v1.2.3
EOF
cat > "${TMP_DIR}/accept-container-shorthand.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    container: name@sha256:${FX_DIGEST}
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
EOF
cat > "${TMP_DIR}/accept-commented-out-lines.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      # uses: actions/checkout@v4
      # image: foo
EOF
cat > "${TMP_DIR}/accept-name-mentions-uses.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - name: "uses: x@v1"
EOF
cat > "${TMP_DIR}/accept-persist-trailing-comment.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false # Read-only job
EOF
cat > "${TMP_DIR}/refuse-flow-uses.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - { uses: actions/cache@v4 }
EOF
cat > "${TMP_DIR}/refuse-flow-container.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    container: { image: foo }
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
EOF
cat > "${TMP_DIR}/refuse-quoted-uses-key.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - "uses": actions/cache@v4
EOF
cat > "${TMP_DIR}/refuse-quoted-checkout-key.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - "uses": actions/checkout@${FX_SHA}
EOF
cat > "${TMP_DIR}/refuse-spaced-colon-checkout.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - uses : actions/checkout@${FX_SHA}
EOF
cat > "${TMP_DIR}/refuse-upper-case-checkout.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false
      - uses: Actions/Checkout@${FX_SHA}
EOF
cat > "${TMP_DIR}/refuse-persist-no-space-comment.yml" <<EOF
on:
  pull_request:
    types: [opened]
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@${FX_SHA}
        with:
          persist-credentials: false# not a comment
EOF

# Expects the checker to accept the fixture with no output.
accept_fixture() {
  local checker="$1" label="$2" file="$3" out rc
  out="$("$checker" "$file")"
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

# Expects the checker to refuse the fixture with exactly the expected output line.
refuse_fixture() {
  local checker="$1" label="$2" file="$3" expected="$4" out rc
  out="$("$checker" "$file")"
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

refuse_fixture check_strict_mode "refuses a plain run: continued on a deeper line" \
  "${TMP_DIR}/refuse-plain-continued.yml" \
  "line 2: multi-line run: does not open with set -euo pipefail"
refuse_fixture check_strict_mode "refuses a quoted \"run\": | block with two commands and no strict line" \
  "${TMP_DIR}/refuse-quoted-key-two-commands.yml" \
  "line 2: multi-line run: does not open with set -euo pipefail"
refuse_fixture check_strict_mode "refuses a - run: | dash-line block with two commands and no strict line" \
  "${TMP_DIR}/refuse-dash-line-block.yml" \
  "line 4: multi-line run: does not open with set -euo pipefail"
refuse_fixture check_strict_mode "refuses flow-style - { run: \"a\" }" \
  "${TMP_DIR}/refuse-flow-style.yml" \
  "line 2: flow-style run: cannot be checked"

accept_fixture check_strict_mode "accepts a single-line run:" "${TMP_DIR}/accept-single-line.yml"
accept_fixture check_strict_mode "accepts a single-command run: | block" "${TMP_DIR}/accept-single-command-block.yml"
accept_fixture check_strict_mode "accepts a comment and blank line before the strict line" \
  "${TMP_DIR}/accept-comment-and-blank-before-strict.yml"
accept_fixture check_strict_mode "accepts run: |- with the strict line first" "${TMP_DIR}/accept-strip-block-strict-first.yml"
accept_fixture check_strict_mode "accepts defaults: run: with shell: and working-directory:" \
  "${TMP_DIR}/accept-defaults-run.yml"

accept_fixture check_hardening "accepts no branches filter with types: [opened]" \
  "${TMP_DIR}/accept-no-branches-filter.yml"
accept_fixture check_hardening "accepts a local uses: ./.github/actions/x" \
  "${TMP_DIR}/accept-local-action.yml"
accept_fixture check_hardening "accepts a pinned action with a trailing # v1.2.3 comment" \
  "${TMP_DIR}/accept-pinned-trailing-comment.yml"
accept_fixture check_hardening "accepts container: name@sha256:<64 hex> shorthand" \
  "${TMP_DIR}/accept-container-shorthand.yml"
accept_fixture check_hardening "accepts commented-out uses: and image: lines" \
  "${TMP_DIR}/accept-commented-out-lines.yml"
accept_fixture check_hardening "accepts a name: that mentions uses: x@v1" \
  "${TMP_DIR}/accept-name-mentions-uses.yml"
accept_fixture check_hardening "accepts persist-credentials: false with a trailing # comment" \
  "${TMP_DIR}/accept-persist-trailing-comment.yml"

refuse_fixture check_hardening "refuses flow-style - { uses: actions/cache@v4 }" \
  "${TMP_DIR}/refuse-flow-uses.yml" \
  "line 11: action is not pinned to a 40-character commit SHA"
refuse_fixture check_hardening "refuses flow-style container: { image: foo }" \
  "${TMP_DIR}/refuse-flow-container.yml" \
  "line 7: container image is not pinned to a sha256 digest"
refuse_fixture check_hardening "refuses a quoted \"uses\": key with a tag" \
  "${TMP_DIR}/refuse-quoted-uses-key.yml" \
  "line 11: action is not pinned to a 40-character commit SHA"
refuse_fixture check_hardening "refuses a quoted \"uses\": key on a checkout step without persist-credentials" \
  "${TMP_DIR}/refuse-quoted-checkout-key.yml" \
  "line 11: checkout persists credentials"
refuse_fixture check_hardening "refuses a space before the colon on a checkout step without persist-credentials" \
  "${TMP_DIR}/refuse-spaced-colon-checkout.yml" \
  "line 11: checkout persists credentials"
refuse_fixture check_hardening "refuses an upper-case Actions/Checkout step without persist-credentials" \
  "${TMP_DIR}/refuse-upper-case-checkout.yml" \
  "line 11: checkout persists credentials"
refuse_fixture check_hardening "refuses persist-credentials: false# with no space before the hash" \
  "${TMP_DIR}/refuse-persist-no-space-comment.yml" \
  "line 8: checkout persists credentials"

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

out="$(check_hardening "$MISSING")"
rc=$?
if (( rc == 1 )) && [[ "$out" == "${MISSING}: unreadable workflow file" ]]; then
  ok "check_hardening refuses a nonexistent path"
else
  fail "check_hardening refuses a nonexistent path (return $rc)"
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
