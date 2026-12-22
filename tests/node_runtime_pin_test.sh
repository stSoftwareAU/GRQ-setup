#!/bin/bash
# Tests for the Node runtime pin in the CI workflows (GitHub issue #34).
#
# Every actions/setup-node step must pin an exact Node release, and that
# release must sit at or above the patched floor for its line:
#   26 -> 26.15.1, 24 -> 24.24.0, 22 -> 22.24.0
# Any other major is unsupported. The step directly after a setup-node step is
# the runtime assertion, and it must assert the runtime before anything is
# installed or processed. Its run content is every non-blank line indented
# deeper than its run: key (the inline value plus any plain-scalar continuation,
# or the lines of a literal block). That content must be exactly one command:
#   test "$(node --version)" = "v<pinned>"
# optionally preceded by one "set -euo pipefail" line in a literal run: |
# block. Anything else is refused, including extra lines before or after the
# test, an inline continuation, and a folded run: >, >- or >+ (refused outright,
# since YAML folds its lines into one command). The assertion must also run
# unconditionally: no if: key, continue-on-error: must be false, and there must
# be no shell: key (the default bash shell runs with -e).
#
# check_node_pins parses a workflow with a small POSIX awk step-record state
# machine and prints one finding per problem. The awk program also reports how
# many setup-node steps it recognised. check_node_pins compares that count with
# a plain grep of every non-comment line that mentions actions/setup-node@, so
# a setup-node step the parser cannot see fails closed. Quoted keys and values
# are accepted. The real workflows must pass. Fixtures written into a mktemp
# directory show that each rule accepts what it should and refuses what it
# should.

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

# Removes quote characters wrapped around a mapping key. Only the text before
# the first colon is touched, so quoted values and run commands keep theirs.
function norm_line(s,   k, head, tail) {
  k = index(s, ":")
  if (k == 0) return s
  head = substr(s, 1, k - 1)
  tail = substr(s, k)
  gsub(DQ, "", head)
  gsub(SQ, "", head)
  return head tail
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
function close_step(   exp_run, present, i, structure_ok) {
  if (follows && follow_nv != "") {
    exp_run = "test \"$(node --version)\" = \"v" follow_nv "\""
    if (cur_shell_key) {
      report("runtime assertion step overrides shell:", step_line)
    }
    if (cur_if_key || (cur_coe_key && cur_coe != "false")) {
      report("runtime assertion is conditional (if:/continue-on-error:)", step_line)
    }
    # Only the assertion, optionally after one set -euo pipefail line in a
    # literal block. A folded block is never accepted.
    structure_ok = !run_folded && (run_n <= 1 || (run_block && run_n == 2 && rl[1] == "set -euo pipefail"))
    if (!structure_ok) {
      report("runtime assertion step must run only the assertion", step_line)
    }
    present = 0
    for (i = 1; i <= run_n; i++) {
      if (rl[i] == exp_run) present = 1
    }
    if (!present) {
      report("missing runtime assertion: the step after setup-node must run " exp_run, follow_line)
    }
  }
  if (cur_setup) {
    check_setup()
    setup_count++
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
  cur_if_key = 0
  cur_coe_key = 0
  cur_coe = ""
  cur_shell_key = 0
  run_n = 0
  split("", rl)
  run_block = 0
  run_folded = 0
  in_run = 0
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
function process_key(raw,   nl, line, v, col) {
  if (!in_step) return
  nl = norm_line(raw)
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?uses:/) {
    sub(/^[[:space:]]*(-[[:space:]]+)?uses:/, "", line)
    if (yaml_value(line) ~ /^actions\/setup-node@/) cur_setup = 1
  }
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?node-version:/) {
    sub(/^[[:space:]]*(-[[:space:]]+)?node-version:/, "", line)
    cur_nv = yaml_value(line)
  }
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?node-version-file:/) {
    sub(/^[[:space:]]*(-[[:space:]]+)?node-version-file:/, "", line)
    cur_nvf = yaml_value(line)
  }
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?if:/) {
    cur_if_key = 1
  }
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?continue-on-error:/) {
    sub(/^[[:space:]]*(-[[:space:]]+)?continue-on-error:/, "", line)
    cur_coe_key = 1
    cur_coe = yaml_value(line)
  }
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?shell:/) {
    cur_shell_key = 1
  }
  line = nl
  if (line ~ /^[[:space:]]*(-[[:space:]]+)?run:/) {
    col = index(nl, "run:") - 1
    sub(/^[[:space:]]*(-[[:space:]]+)?run:/, "", line)
    v = trim(line)
    in_run = 1
    run_col = col
    if (v ~ /^[|][-+0-9]*$/) {
      run_block = 1
    } else if (v ~ /^[>][-+0-9]*$/) {
      run_folded = 1
    } else {
      run_add(v)
    }
  }
}

# Adds one non-blank line of run content. Blank lines are not content.
function run_add(t) {
  if (t == "") return
  run_n++
  rl[run_n] = t
}

{
  raw = $0
  if (in_run) {
    if (raw ~ /^[[:space:]]*$/) next
    if (indent_of(raw) > run_col) {
      run_add(trim(raw))
      next
    }
    in_run = 0
  }
  if (raw ~ /^[[:space:]]*#/) next
  if (raw ~ /^[[:space:]]*$/) next
  if (raw ~ /^[[:space:]]*steps:[[:space:]]*(#.*)?$/) {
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
  printf("@@setup-node-steps %d\n", setup_count)
}
'

# check_node_pins <workflow-file>
# Prints one finding per problem, prefixed with the file name. Returns 1 if
# there is any finding, 0 otherwise. The awk trailer line that carries the
# recognised setup-node step count is stripped before printing. If the grep
# count of setup-node lines differs from that parsed count, a finding is added.
check_node_pins() {
  local wf="$1" findings parsed mentioned rc bad=0
  if [[ ! -r "$wf" ]]; then
    printf '%s: unreadable workflow file\n' "$wf"
    return 1
  fi
  findings="$(awk -v file="$wf" "$CHECK_AWK" "$wf")"
  rc=$?
  if (( rc != 0 )); then
    printf '%s: awk parser failed (exit %d)\n' "$wf" "$rc"
    return 1
  fi
  parsed="$(printf '%s\n' "$findings" | sed -n 's/^@@setup-node-steps //p')"
  findings="$(printf '%s\n' "$findings" | sed '/^@@setup-node-steps /d')"
  mentioned="$(grep -vE '^[[:space:]]*#' "$wf" | grep -c 'actions/setup-node@')"
  if [[ -n "$findings" ]]; then
    printf '%s\n' "$findings"
    bad=1
  fi
  if [[ "$mentioned" != "$parsed" ]]; then
    printf '%s: setup-node steps not parsed: %s mentioned, %s recognised\n' "$wf" "$mentioned" "$parsed"
    bad=1
  fi
  return "$bad"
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

# Emits an assertion step for version $1 with optional extra key lines $2.
assert_step_keys() {
  printf '%s\n' '      - name: Assert Node runtime'
  if [[ -n "$2" ]]; then printf '%s\n' "$2"; fi
  printf '%s\n' "        run: test \"\$(node --version)\" = \"v$1\""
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

ASSERT_COMMENTED='      - name: Assert Node runtime
        # run: test "$(node --version)" = "v26.15.1"'

ASSERT_QUOTED_KEYS='      - "name": Assert Node runtime
        "continue-on-error": false
        "run": test "$(node --version)" = "v26.15.1"'

# Assertion steps that run more than the assertion, or that override the shell.
ASSERT_FOLDED_EXTRA='      - name: Assert Node runtime
        run: >
          test "$(node --version)" = "v26.15.1"
          || true'

ASSERT_FOLDED_ONLY='      - name: Assert Node runtime
        run: >
          test "$(node --version)" = "v26.15.1"'

ASSERT_INLINE_CONT='      - name: Assert Node runtime
        run: test "$(node --version)" = "v26.15.1"
          || true'

ASSERT_BLOCK_TRUE='      - name: Assert Node runtime
        run: |
          test "$(node --version)" = "v26.15.1"
          true'

ASSERT_BLOCK_ECHO='      - name: Assert Node runtime
        run: |
          echo start
          test "$(node --version)" = "v26.15.1"'

ASSERT_BLOCK_SHELL='      - name: Assert Node runtime
        shell: bash {0}
        run: |
          test "$(node --version)" = "v26.15.1"'

SETUP_NAME_FIRST='      - name: Set up Node
        uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          node-version: "26.15.1"'

SETUP_NAME_FIRST_LTS='      - name: Set up Node
        uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          node-version: "lts/*"'

SETUP_NVMRC='      - uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          node-version-file: .nvmrc'

SETUP_CACHE_ONLY='      - uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          cache: npm'

SETUP_DQ_USES='      - uses: "actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020"
        with:
          node-version: "26.15.1"'

SETUP_DQ_USES_LTS='      - uses: "actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020"
        with:
          node-version: "lts/*"'

SETUP_QUOTED_USES_KEY_LTS='      - "uses": actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          node-version: "lts/*"'

SETUP_QUOTED_KEYS='      - "uses": actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020
        with:
          "node-version": "26.15.1"'

STEPS_PLAIN='    steps:'

# write_fixture <path> <setup-step> <assert-step> <tail-step> [steps-line]
# Mirrors the shape of markdown-lint.yml. Empty arguments are left out. The
# steps line defaults to a plain "steps:" key.
write_fixture() {
  local out="$1" setup="$2" assert="$3" tail="$4" steps_line="${5:-$STEPS_PLAIN}"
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
EOF
    printf '%s\n' "$steps_line"
    cat <<'EOF'
      # actions/checkout@v4
      - uses: actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5
      # actions/setup-node@v4
EOF
    printf '%s\n' "$setup"
    if [[ -n "$assert" ]]; then printf '%s\n' "$assert"; fi
    if [[ -n "$tail" ]]; then printf '%s\n' "$tail"; fi
  } > "$out"
}

# accept_case <label> <name> <setup> <assert> <tail> [steps-line]
accept_case() {
  local label="$1" name="$2" file out rc
  file="${TMP_DIR}/${name}.yml"
  write_fixture "$file" "$3" "$4" "$5" "${6:-$STEPS_PLAIN}"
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
accept_case "steps: with a trailing comment" accept-steps-comment \
  "$(setup_step '"26.15.1"')" "$(assert_step 26.15.1)" "$TAIL_NPM" '    steps:   # lint'
accept_case "double-quoted uses value" accept-dq-uses \
  "$SETUP_DQ_USES" "$(assert_step 26.15.1)" "$TAIL_NPM"
accept_case "quoted uses and node-version keys with quoted run and name keys" accept-quoted-keys \
  "$SETUP_QUOTED_KEYS" "$ASSERT_QUOTED_KEYS" "$TAIL_NPM"
accept_case "assertion with continue-on-error: false" accept-coe-false \
  "$(setup_step '"26.15.1"')" "$(assert_step_keys 26.15.1 '        continue-on-error: false')" "$TAIL_NPM"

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
  "missing runtime assertion: the step after setup-node must run" "$(setup_step '"26.15.1"')" "" "$TAIL_NPM"
refuse_case "26.15.1 with assertion for v26.15.0" refuse-mismatch \
  "missing runtime assertion: the step after setup-node must run" "$(setup_step '"26.15.1"')" "$(assert_step 26.15.0)" "$TAIL_NPM"
refuse_case "26.15.1 as the last step" refuse-last-step \
  "missing runtime assertion: no step follows the setup-node step" "$(setup_step '"26.15.1"')" "" ""
refuse_case "node-version-file .nvmrc" refuse-nvmrc \
  "unverifiable node-version-file" "$SETUP_NVMRC" "$(assert_step 26.15.1)" "$TAIL_NPM"
refuse_case "setup-node with cache but no node-version" refuse-cache-only \
  "missing node-version" "$SETUP_CACHE_ONLY" "$(assert_step 26.15.1)" "$TAIL_NPM"
refuse_case "lts/* in double-quoted uses value" refuse-dq-uses-lts \
  "floating node-version" "$SETUP_DQ_USES_LTS" "$(assert_step 'lts/*')" "$TAIL_NPM"
refuse_case "lts/* with quoted \"uses\" key" refuse-quoted-uses-key-lts \
  "floating node-version" "$SETUP_QUOTED_USES_KEY_LTS" "$(assert_step 'lts/*')" "$TAIL_NPM"
refuse_case "name-first layout with lts/*" refuse-name-first-lts \
  "floating node-version" "$SETUP_NAME_FIRST_LTS" "$(assert_step 'lts/*')" "$TAIL_NPM"
refuse_case "name-first 26.15.1 with no assertion step" refuse-name-first-no-assert \
  "missing runtime assertion: the step after setup-node must run" "$SETUP_NAME_FIRST" "" "$TAIL_NPM"
refuse_case "assertion step with if: false" refuse-if-false \
  "runtime assertion is conditional (if:/continue-on-error:)" "$(setup_step '"26.15.1"')" \
  "$(assert_step_keys 26.15.1 '        if: false')" "$TAIL_NPM"
refuse_case "assertion step with if: always()" refuse-if-always \
  "runtime assertion is conditional (if:/continue-on-error:)" "$(setup_step '"26.15.1"')" \
  "$(assert_step_keys 26.15.1 '        if: always()')" "$TAIL_NPM"
refuse_case "assertion step with continue-on-error: true" refuse-coe-true \
  "runtime assertion is conditional (if:/continue-on-error:)" "$(setup_step '"26.15.1"')" \
  "$(assert_step_keys 26.15.1 '        continue-on-error: true')" "$TAIL_NPM"
refuse_case "assertion run line commented out" refuse-assert-commented \
  "missing runtime assertion: the step after setup-node must run" "$(setup_step '"26.15.1"')" \
  "$ASSERT_COMMENTED" "$TAIL_NPM"
refuse_case "folded run: > with the test line and || true" refuse-folded-extra \
  "runtime assertion step must run only the assertion" "$(setup_step '"26.15.1"')" "$ASSERT_FOLDED_EXTRA" "$TAIL_NPM"
refuse_case "folded run: > with only the test line" refuse-folded-only \
  "runtime assertion step must run only the assertion" "$(setup_step '"26.15.1"')" "$ASSERT_FOLDED_ONLY" "$TAIL_NPM"
refuse_case "inline run with a deeper-indented || true continuation" refuse-inline-continuation \
  "runtime assertion step must run only the assertion" "$(setup_step '"26.15.1"')" "$ASSERT_INLINE_CONT" "$TAIL_NPM"
refuse_case "run: | block with the test line then true" refuse-block-trailing \
  "runtime assertion step must run only the assertion" "$(setup_step '"26.15.1"')" "$ASSERT_BLOCK_TRUE" "$TAIL_NPM"
refuse_case "run: | block with echo start before the test line" refuse-block-leading \
  "runtime assertion step must run only the assertion" "$(setup_step '"26.15.1"')" "$ASSERT_BLOCK_ECHO" "$TAIL_NPM"
refuse_case "assertion step with shell: bash {0}" refuse-shell-override \
  "runtime assertion step overrides shell:" "$(setup_step '"26.15.1"')" "$ASSERT_BLOCK_SHELL" "$TAIL_NPM"

# Setup-node step under flow-style steps: the parser cannot see it, so the
# grep count and the parsed count disagree and the cross-check refuses.
FLOW_FIXTURE="${TMP_DIR}/refuse-flow-steps.yml"
cat > "$FLOW_FIXTURE" <<'EOF'
name: Markdown Lint
on: [push]
jobs:
  markdownlint:
    runs-on: ubuntu-latest
    steps: [{uses: actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020, with: {node-version: "26.15.1"}}]
EOF
out="$(check_node_pins "$FLOW_FIXTURE")"; rc=$?
if (( rc == 1 )) && [[ "$out" == *"setup-node steps not parsed: 1 mentioned, 0 recognised"* ]]; then
  ok "refuses setup-node under flow-style steps (count cross-check)"
else
  fail "refuses setup-node under flow-style steps (expected finding: setup-node steps not parsed: 1 mentioned, 0 recognised)"
  [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/        /'
fi

# An awk failure must be reported, not read as an empty set of findings. A fake
# awk that exits 3 is put first on PATH for this one call.
AWK_FAIL_BIN="${TMP_DIR}/fakebin"
mkdir -p "$AWK_FAIL_BIN"
printf '#!/bin/sh\nexit 3\n' > "${AWK_FAIL_BIN}/awk"
chmod +x "${AWK_FAIL_BIN}/awk"
AWK_FAIL_FILE="${TMP_DIR}/refuse-awk-failure.yml"
write_fixture "$AWK_FAIL_FILE" "$(setup_step '"26.15.1"')" "$(assert_step 26.15.1)" "$TAIL_NPM"
out="$(PATH="${AWK_FAIL_BIN}:$PATH" check_node_pins "$AWK_FAIL_FILE")"; rc=$?
if (( rc == 1 )) && [[ "$out" == *"awk parser failed (exit 3)"* ]]; then
  ok "refuses when the awk parser fails (exit 3)"
else
  fail "refuses when the awk parser fails (expected finding: awk parser failed (exit 3))"
  [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/        /'
fi

# A workflow path that does not exist must be refused, not skipped.
MISSING_FILE="${TMP_DIR}/does-not-exist.yml"
out="$(check_node_pins "$MISSING_FILE")"; rc=$?
if (( rc == 1 )) && [[ "$out" == *"unreadable workflow file"* ]]; then
  ok "refuses an unreadable workflow path"
else
  fail "refuses an unreadable workflow path (expected finding: unreadable workflow file)"
  [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/        /'
fi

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
