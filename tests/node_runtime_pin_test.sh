#!/bin/bash
# Tests for the Node runtime pin in the CI workflows (GitHub issue #34).
#
# Every actions/setup-node step must pin an exact Node release, and that
# release must sit at or above the patched floor for its line:
#   26 -> 26.15.1, 24 -> 24.24.0, 22 -> 22.24.0
# Any other major is unsupported. The step directly after a setup-node step
# must assert the runtime before anything is installed or processed:
#   test "$(node --version)" = "v<pinned>"
#
# check_node_pins parses a workflow with a small POSIX awk step-record state
# machine and prints one finding per problem. The real workflows must pass.
# Fixtures written into a mktemp directory show that each rule accepts what
# it should and refuses what it should.

# SC2016: the workflow fixtures and the awk program are deliberately
# single-quoted, so `$` must not expand.
# shellcheck disable=SC2016

set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"

PASS=0
FAIL=0
FAILED_TESTS=()

ok()   { printf '  ok   - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL - %s\n' "$1"; FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); }

# awk program behind check_node_pins. It is kept in one variable and uses only
# POSIX awk features (no gawk extensions). Quote characters come from sprintf,
# so the program never needs a single quote of its own.
CHECK_AWK='
BEGIN {
  SQ = sprintf("%c", 39)
  DQ = sprintf("%c", 34)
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

# Value of a "key: value" fragment: quotes are stripped and a trailing
# " # comment" on a plain scalar is removed.
function yaml_value(s,   v, q, rest, close_pos) {
  v = trim(s)
  q = substr(v, 1, 1)
  if (q == DQ || q == SQ) {
    rest = substr(v, 2)
    close_pos = index(rest, q)
    if (close_pos == 0) return ""
    return substr(rest, 1, close_pos - 1)
  }
  sub(/(^|[[:space:]])#.*$/, "", v)
  return trim(v)
}

function report(msg, ln) {
  printf("%s:%d: %s\n", file, ln, msg)
}

# Pin rules for one setup-node step (cur_* hold its captured keys).
function check_setup(   p, f, fl, maj, below) {
  if (cur_nv == "") {
    if (cur_nvf != "") {
      report("unverifiable node-version-file (" cur_nvf ", no node-version to assert)", step_line)
    } else {
      report("missing node-version", step_line)
    }
    return
  }
  if (cur_nv !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) {
    report("floating node-version \"" cur_nv "\" (pin one exact patched release)", step_line)
    return
  }
  split(cur_nv, p, /\./)
  maj = p[1] + 0
  fl = ""
  if (maj == 26) { fl = "26.15.1" } else if (maj == 24) { fl = "24.24.0" } else if (maj == 22) { fl = "22.24.0" }
  if (fl == "") {
    report("unsupported Node line " cur_nv " (supported lines: 26, 24, 22)", step_line)
    return
  }
  split(fl, f, /\./)
  below = (p[1] + 0 < f[1] + 0) || (p[1] + 0 == f[1] + 0 && (p[2] + 0 < f[2] + 0 || (p[2] + 0 == f[2] + 0 && p[3] + 0 < f[3] + 0)))
  if (below) {
    report("below patched floor: " cur_nv " < " fl, step_line)
  }
}

# Finishes the current step. Its run command is complete by now, so this is
# where the assertion owed by the previous setup-node step is checked.
function close_step(   exp_run) {
  if (follows && follow_nv != "") {
    exp_run = "test \"$(node --version)\" = \"v" follow_nv "\""
    if (run_cmd != exp_run) {
      report("missing runtime assertion: the step after setup-node must run " exp_run, follow_line)
    }
  }
  if (cur_setup) {
    check_setup()
  }
  last_setup = cur_setup
  last_nv = cur_setup ? cur_nv : ""
  last_line = step_line
  in_step = 0
}

function start_step(ln) {
  if (in_step) close_step()
  in_step = 1
  step_line = ln
  cur_setup = 0
  cur_nv = ""
  cur_nvf = ""
  run_cmd = ""
  run_done = 0
  blk_set = 0
  in_block = 0
  follows = last_setup
  follow_nv = last_nv
  follow_line = last_line
}

# Ends a steps: list (or the file). A setup-node step that is last in its list
# has no successor to carry its assertion.
function close_list() {
  if (in_step) close_step()
  if (last_setup && last_nv != "") {
    report("missing runtime assertion: no step follows the setup-node step", last_line)
  }
  last_setup = 0
  last_nv = ""
  last_line = 0
  in_step = 0
  in_steps = 0
}

# Captures the keys of one step from a line (comments were already dropped).
function process_key(raw,   line, v, col) {
  if (!in_step) return
  line = raw
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*actions\/setup-node@/) {
    cur_setup = 1
  }
  line = raw
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?node-version:/) {
    sub(/^[[:space:]]*(-[[:space:]]+)?node-version:/, "", line)
    cur_nv = yaml_value(line)
  }
  line = raw
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?node-version-file:/) {
    sub(/^[[:space:]]*(-[[:space:]]+)?node-version-file:/, "", line)
    cur_nvf = yaml_value(line)
  }
  line = raw
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?run:/) {
    col = index(raw, "run:") - 1
    sub(/^[[:space:]]*(-[[:space:]]+)?run:/, "", line)
    v = trim(line)
    if (v ~ /^[|>][-+0-9]*$/) {
      in_block = 1
      block_col = col
    } else if (!run_done) {
      run_cmd = v
      run_done = 1
    }
  }
}

# One content line of a block scalar run command. The first non-blank line is
# the command, except that a leading "set -euo pipefail" is skipped.
function block_line(raw,   t) {
  t = trim(raw)
  if (t == "") return
  if (!run_done) {
    if (t == "set -euo pipefail" && !blk_set) {
      blk_set = 1
      return
    }
    run_cmd = t
    run_done = 1
  }
}

{
  raw = $0
  if (raw ~ /^[[:space:]]*#/) next
  if (in_block) {
    if (raw ~ /^[[:space:]]*$/) next
    if (indent_of(raw) > block_col) {
      block_line(raw)
      next
    }
    in_block = 0
  }
  if (raw ~ /^[[:space:]]*$/) next
  if (raw ~ /^[[:space:]]*steps:[[:space:]]*$/) {
    if (in_steps) close_list()
    in_steps = 1
    steps_col = indent_of(raw)
    step_dash = -1
    next
  }
  if (!in_steps) next
  isdash = (raw ~ /^[[:space:]]*-[[:space:]]+[^[:space:]]/)
  if (!isdash && indent_of(raw) <= steps_col) {
    close_list()
    next
  }
  if (isdash && step_dash < 0) step_dash = indent_of(raw)
  if (isdash && indent_of(raw) == step_dash) start_step(NR)
  process_key(raw)
}

END {
  if (in_steps) close_list()
}
'

# check_node_pins <workflow-file>
# Prints one finding per problem, prefixed with the file name. Returns 1 if
# there is any finding, 0 otherwise.
check_node_pins() {
  local wf="$1" findings
  if [[ ! -r "$wf" ]]; then
    printf '%s: unreadable workflow file\n' "$wf"
    return 1
  fi
  findings="$(awk -v file="$wf" "$CHECK_AWK" "$wf")"
  if [[ -n "$findings" ]]; then
    printf '%s\n' "$findings"
    return 1
  fi
  return 0
}

# --- real workflows ----------------------------------------------------------
SETUP_NODE_TOTAL=0
for wf in "${REPO_DIR}"/.github/workflows/*.yml "${REPO_DIR}"/.github/workflows/*.yaml; do
  [[ -f "$wf" ]] || continue
  n="$(grep -cE '^[[:space:]-]*uses:[[:space:]]*actions/setup-node@' "$wf")"
  SETUP_NODE_TOTAL=$((SETUP_NODE_TOTAL + n))
  if out="$(check_node_pins "$wf")"; then
    ok "node pins clean: ${wf##*/}"
  else
    fail "node pins clean: ${wf##*/}"
    printf '%s\n' "$out" | sed 's/^/        /'
  fi
done

if (( SETUP_NODE_TOTAL > 0 )); then
  ok "at least one actions/setup-node step found in the workflows"
else
  fail "at least one actions/setup-node step found in the workflows"
fi

# --- fixtures ----------------------------------------------------------------
TMP_DIR="$(mktemp -d)" || { echo "mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$TMP_DIR"' EXIT

# Emits a setup-node step; $1 is the raw YAML value of node-version.
setup_step() {
  printf '%s\n' \
    '      - uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020' \
    '        with:' \
    "          node-version: $1"
}

# Emits an inline assertion step for version $1 (without the leading v).
assert_step() {
  printf '%s\n' \
    '      - name: Assert Node runtime' \
    "        run: test \"\$(node --version)\" = \"v$1\""
}

TAIL_NPM='      - name: Install markdownlint-cli2
        run: npm install -g markdownlint-cli2'

ASSERT_BLOCK='      - name: Assert Node runtime
        run: |
          test "$(node --version)" = "v26.15.1"'

ASSERT_BLOCK_SET='      - name: Assert Node runtime
        run: |
          set -euo pipefail
          test "$(node --version)" = "v26.15.1"'

SETUP_NAME_FIRST='      - name: Set up Node
        uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          node-version: "26.15.1"'

SETUP_NVMRC='      - uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          node-version-file: .nvmrc'

# write_fixture <path> <setup-step> <assert-step> <tail-step>
# Mirrors the shape of markdown-lint.yml. Empty arguments are left out.
write_fixture() {
  local out="$1" setup="$2" assert="$3" tail="$4"
  {
    cat <<'EOF'
name: Markdown Lint

on:
  pull_request:
    branches: ["*"]
  push:
    branches: [main, master]

permissions:
  contents: read

jobs:
  markdownlint:
    runs-on: ubuntu-latest
    steps:
      # actions/checkout@v4
      - uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5
      # actions/setup-node@v4
EOF
    printf '%s\n' "$setup"
    if [[ -n "$assert" ]]; then printf '%s\n' "$assert"; fi
    if [[ -n "$tail" ]]; then printf '%s\n' "$tail"; fi
  } > "$out"
}

# accept_case <label> <name> <setup> <assert> <tail>
accept_case() {
  local label="$1" name="$2" file out rc
  file="${TMP_DIR}/${name}.yml"
  write_fixture "$file" "$3" "$4" "$5"
  out="$(check_node_pins "$file")"; rc=$?
  if (( rc == 0 )) && [[ -z "$out" ]]; then
    ok "accepts $label"
  else
    fail "accepts $label"
    [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/        /'
  fi
}

# refuse_case <label> <name> <finding-text> <setup> <assert> <tail>
refuse_case() {
  local label="$1" name="$2" needle="$3" file out rc
  file="${TMP_DIR}/${name}.yml"
  write_fixture "$file" "$4" "$5" "$6"
  out="$(check_node_pins "$file")"; rc=$?
  if (( rc == 1 )) && [[ "$out" == *"$needle"* ]]; then
    ok "refuses $label"
  else
    fail "refuses $label (expected finding: $needle)"
    [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/        /'
  fi
}

# Accepted cases.
accept_case "exact 26.15.1 with inline assertion" accept-26-15-1 \
  "$(setup_step '"26.15.1"')" "$(assert_step 26.15.1)" "$TAIL_NPM"
accept_case "single-quoted '26.15.1'" accept-single-quoted \
  "$(setup_step "'26.15.1'")" "$(assert_step 26.15.1)" "$TAIL_NPM"
accept_case "newer patched 26.16.0" accept-26-16-0 \
  "$(setup_step '"26.16.0"')" "$(assert_step 26.16.0)" "$TAIL_NPM"
accept_case "24.24.0" accept-24-24-0 \
  "$(setup_step '"24.24.0"')" "$(assert_step 24.24.0)" "$TAIL_NPM"
accept_case "22.24.0" accept-22-24-0 \
  "$(setup_step '"22.24.0"')" "$(assert_step 22.24.0)" "$TAIL_NPM"
accept_case "assertion as run block scalar" accept-block \
  "$(setup_step '"26.15.1"')" "$ASSERT_BLOCK" "$TAIL_NPM"
accept_case "assertion as run block scalar after set -euo pipefail" accept-block-set \
  "$(setup_step '"26.15.1"')" "$ASSERT_BLOCK_SET" "$TAIL_NPM"
accept_case "uses: on a line after - name: Set up Node" accept-name-first \
  "$SETUP_NAME_FIRST" "$(assert_step 26.15.1)" "$TAIL_NPM"

# Refused cases. Each fixture is otherwise valid, so only the probed rule fires.
refuse_case "floating lts/*" refuse-lts \
  "floating node-version" "$(setup_step '"lts/*"')" "$(assert_step 'lts/*')" "$TAIL_NPM"
refuse_case "floating 26.x" refuse-26-x \
  "floating node-version" "$(setup_step '"26.x"')" "$(assert_step 26.x)" "$TAIL_NPM"
refuse_case "floating bare 26" refuse-bare-26 \
  "floating node-version" "$(setup_step 26)" "$(assert_step 26)" "$TAIL_NPM"
refuse_case "26.15.0 below floor" refuse-26-15-0 \
  "below patched floor" "$(setup_step '"26.15.0"')" "$(assert_step 26.15.0)" "$TAIL_NPM"
refuse_case "24.23.9 below floor" refuse-24-23-9 \
  "below patched floor" "$(setup_step '"24.23.9"')" "$(assert_step 24.23.9)" "$TAIL_NPM"
refuse_case "22.23.0 below floor" refuse-22-23-0 \
  "below patched floor" "$(setup_step '"22.23.0"')" "$(assert_step 22.23.0)" "$TAIL_NPM"
refuse_case "20.20.0 unsupported line" refuse-20-20-0 \
  "unsupported Node line" "$(setup_step '"20.20.0"')" "$(assert_step 20.20.0)" "$TAIL_NPM"
refuse_case "26.15.1 with no assertion step" refuse-no-assert \
  "missing runtime assertion" "$(setup_step '"26.15.1"')" "" "$TAIL_NPM"
refuse_case "26.15.1 with assertion for v26.15.0" refuse-mismatch \
  "missing runtime assertion" "$(setup_step '"26.15.1"')" "$(assert_step 26.15.0)" "$TAIL_NPM"
refuse_case "26.15.1 as the last step" refuse-last-step \
  "missing runtime assertion" "$(setup_step '"26.15.1"')" "" ""
refuse_case "node-version-file .nvmrc" refuse-nvmrc \
  "unverifiable node-version-file" "$SETUP_NVMRC" "$(assert_step 26.15.1)" "$TAIL_NPM"

# --- summary -----------------------------------------------------------------
echo
echo "node_runtime_pin_test.sh: $PASS passed, $FAIL failed"
if (( FAIL > 0 )); then
  for t in "${FAILED_TESTS[@]}"; do
    echo "  - $t"
  done
  exit 1
fi
exit 0
