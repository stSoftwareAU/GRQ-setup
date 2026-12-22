# PR Summary — Issue #34: Pin Node to an exact patched release in `markdown-lint.yml`

## Summary

`markdown-lint.yml` selected the floating `lts/*`. The latest readable run installed Node 26.13.1, which is below the 26.15.1 patched floor. This PR does three things:

- It pins `actions/setup-node` to `node-version: "26.15.1"`.
- It adds an `Assert Node runtime` step directly after setup-node, running `test "$(node --version)" = "v26.15.1"`. A different runtime fails the job before `npm install` or lint runs.
- It adds `tests/node_runtime_pin_test.sh`, which validates every `actions/setup-node` step in the workflows, and wires it into `./quality.sh`.

The code is complete. Every PR job was reproduced locally with no failure, but CI on this PR has not run yet, so criterion 3 stays open as merge verification only. Part of #34.

## Spec

### Intent and Rationale

- A floating alias lets CI pick up a vulnerable Node, so the pin names one exact patched release.
- The assertion catches a runner or cache that serves a different binary.
- The issue's coding guidelines require a workflow behaviour change to extend the repository's workflow validator. This repository's validators are the `tests/*_test.sh` checks, so the new rule lives in `tests/node_runtime_pin_test.sh`, next to `tests/deno_version_pin_test.sh`.

### Essential Design Decisions

- **Patched floors.** The validator holds these floors, taken from the issue: 26 → 26.15.1, 24 → 24.24.0, 22 → 22.24.0. Any other major is refused as unsupported, and so is a `node-version-file`, because the version it selects cannot be checked. A future pin bump must keep the setup-node version and the assertion version in step.
- **What the step after setup-node may run.** It must run exactly the assertion. A literal `run: |` block may put one `set -euo pipefail` line before it. The validator refuses all of these on that step:
  - `if:`
  - `continue-on-error:` with any value other than `false`
  - `shell:`
  - a folded scalar (`>`)
  - a continuation line
  - any extra command
- **Fail closed.** The validator counts every non-comment line that mentions `actions/setup-node@` and compares that count with the number of steps its parser recognised. A step the parser cannot read fails the check instead of passing as clean. A non-zero exit from awk fails the check too.
- **Left unchanged, as the issue asks.** Action SHA pins, permissions, triggers, the job and check names, and the unpinned `npm install -g markdownlint-cli2` line all stay as they were.

### Undiscoverable Facts

- Intent revalidation: unverified — reviewed Develop@66f520f5a1fc — since 2026-12-22T02:00:33Z (issue opened). The worker's check was unverified, so I checked it myself:
  - `gh api "repos/stSoftwareAU/GRQ-setup/commits?sha=Develop&since=2026-12-22T02:00:33Z&path=.github/workflows/markdown-lint.yml"` returned no commits.
  - The repository has no INTENT.md.
  - Classification: **actionable**.
- `gh api repos/nodejs/node/releases/tags/v26.15.1` shows v26.15.1 published on 2026-12-17T15:17:57Z. It is the advisory-named fixed release, so release-age quarantine does not apply.
- `./quality.sh` already fails on the base `Develop` on this host (GNU bash 5.2.37, GNU coreutils), in `tests/input_validation_test.sh` and `tests/per_user_password_test.sh`. A checkout of `origin/Develop` gives the same failures, and no CI workflow runs `quality.sh`. They are filed as #35 and are not touched here.

## Evidence

This is a CI-only change with no UI. The evidence is test output.

```mermaid
flowchart LR
    A[checkout] --> B["setup-node<br/>node-version: 26.15.1"]
    B --> C{"Assert Node runtime<br/>node --version = v26.15.1?"}
    C -->|no| F[job fails before any install]
    C -->|yes| D[npm install markdownlint-cli2] --> E[markdownlint-cli2]
```

- **Red run before the pin.** `bash tests/node_runtime_pin_test.sh < /dev/null` was run on the unfixed workflow. It failed only on `node pins clean: markdown-lint.yml`, with these findings:
  - `floating node-version "lts/*"`
  - `missing runtime assertion`
- **Green run after the pin.** The same test passes. At the final head it reports 47 passed, 0 failed.
- **Old workflow still refused.** `check_node_pins` on `git show origin/Develop:.github/workflows/markdown-lint.yml` still returns 1 with both findings at the final head.
- **Issue numbers this diff cites:**
  - #34: Pin Node to an exact patched release in `markdown-lint.yml`
  - #35: quality.sh fails on bash 5.2 / GNU coreutils: xml_escape patsub_replacement and stat -f mode check (pre-existing, filed this run and cited only here)

## Acceptance Criteria

<!-- vibe-spec-review inputs="diff+issue-body" -->

- **met** — Every Node selection named above is an exact release at or above its line's patched floor. — evidence: `.github/workflows/markdown-lint.yml` line 21 (`node-version: "26.15.1"`); `tests/node_runtime_pin_test.sh` real-workflow check — reviewer: met
- **met** — The job fails if the effective Node differs from the pin, before any input is processed. — evidence: `.github/workflows/markdown-lint.yml` lines 22-23 (`Assert Node runtime`, before `npm install`); `tests/node_runtime_pin_test.sh` refusal fixtures for a missing, mismatched, conditional or neutralised assertion — reviewer: met
- **partial** — CI on the PR passes, with no check weakened or removed. — evidence: the diff removes no workflow step, job, trigger, permission or `quality.sh` check; every PR job reproduced locally on the head with no failure (see Test Plan, "Local CI reproduction") — reviewer: partial — reason: no PR exists yet, so no PR CI run exists, and the markdown job ran locally on Node v24.24.0 because the 26.15.1 binary download was blocked — remaining: merge-verification-only
- **unrequested** — `tests/node_runtime_pin_test.sh`, the workflow validator for the new pin and assertion rule — reviewer: unrequested — reason: the guidelines require a workflow behaviour change to extend the repository's workflow validator, with positive and negative tests
- **unrequested** — `quality.sh` registers the new test in the `bash -n` list and the test run — reviewer: unrequested — reason: wires the validator in the same way as every other `tests/*_test.sh`
- **unrequested** — `README.md` gets a test-table row and an updated `markdown-lint.yml` row — reviewer: unrequested — reason: "A Code Change Owes a Docs Change" applies, because the diff adds a test to the listed suite and changes what the workflow enforces

## Standards Review

<!-- vibe-standards-review inputs="diff+CODING-STANDARDS.md" -->

- **violation** — gate over text: a commented `steps:` line or a quoted `uses:` key or value was skipped and reported clean — evidence: `tests/node_runtime_pin_test.sh:208` — reason: fixed in this diff (comment-tolerant `steps:`, quote normalisation, grep-versus-parsed count cross-check, fixtures)
- **violation** — gate over text: an assertion step with `if:` or `continue-on-error: true` was accepted — evidence: `tests/node_runtime_pin_test.sh:103` — reason: fixed in this diff (conditional-assertion finding and fixtures)
- **violation** — gate over text: only the first line of the assertion's `run:` was read, so a folded `>`, a continuation `|| true` or a `shell:` override passed — evidence: `tests/node_runtime_pin_test.sh:208` — reason: fixed in this diff (the whole run content is checked, `shell:` is refused, fixtures added)
- **violation** — a test must be able to fail: the name-first layout had only an accepting fixture — evidence: `tests/node_runtime_pin_test.sh:382` — reason: fixed in this diff (two refused name-first twins)
- **violation** — fail loud: awk's exit status was discarded — evidence: `tests/node_runtime_pin_test.sh:240` — reason: fixed in this diff (non-zero exit is a finding, tested with a failing fake `awk`)
- **violation** — every branch outcome needs a test: `missing node-version` and `unreadable workflow file` had no fixture — evidence: `tests/node_runtime_pin_test.sh:78` — reason: fixed in this diff
- **violation** — a code change owes a docs change: the README test table did not list the new test — evidence: `quality.sh:108` — reason: fixed in this diff (`README.md` row added)
- **clean** — Workflow correctness (pin and assertion agree, the assertion comes before install, SHA pins and permissions unchanged), no secrets or hidden paths beyond `.github/`, `mktemp -d` fixtures removed by a trap, bash 3.2 and BSD portability, Australian English, insertion points. The standards mark no rule "by review only"; the reviewer checked Australian English, doc-comment insertion points and issue-number provenance as the reader-enforced rules. No existing test's expectations changed.

## Test Plan

- **Added `tests/node_runtime_pin_test.sh`.** It has 47 checks:
  - The real workflows: every file under `.github/workflows/` is clean, and a positive control requires at least one setup-node step.
  - Accepted fixtures: exact, quoted and newer pins on the 26, 24 and 22 lines, block-scalar assertions, the name-first layout, and quoted keys.
  - Refused fixtures: each asserts its specific finding text and is otherwise valid. They cover floating aliases (`lts/*`, `26.x`, `26`), below-floor pins, an unsupported line, `node-version-file`, missing `node-version`, a missing or mismatched assertion, setup-node as the last step, conditional assertions, folded or extra-command or continuation or `shell:` assertions, a commented-out `run:`, flow-style steps (the count cross-check), awk failure, and an unreadable path.
- **Wired into `quality.sh`** in the `bash -n` list and the test run.
- **No existing test was edited.**
- **Results at the final head:**
  - `bash tests/node_runtime_pin_test.sh < /dev/null`: 47 passed, 0 failed.
  - `shellcheck tests/node_runtime_pin_test.sh`: clean.
  - `bash tests/readme_documentation_test.sh < /dev/null`: 8 passed.
- **`./quality.sh < /dev/null` was run on the final head.** bash -n, shellcheck, markdownlint and every test except two pass. The two failures already exist on `origin/Develop`:
  - `tests/input_validation_test.sh`: `xml_escape` breaks under bash 5.2 `patsub_replacement`.
  - `tests/per_user_password_test.sh`: `stat -f` on GNU coreutils.

  They are tracked in #35. No CI workflow runs `quality.sh`.
- **Portability limit.** The awk parser was run under mawk only, because no BWK awk is installed on this host. It uses POSIX awk features only.
- **Local CI reproduction at the final head.** All five workflows run only on `pull_request`, and this pass may not open the PR, so `gh run list` shows no runs for this branch. Each job was reproduced locally instead:
  - **Markdown Lint.** `npm install -g markdownlint-cli2` (v0.25.0, the same unpinned install CI runs), then `markdownlint-cli2`: 0 issues in 15 files. This ran on Node v24.24.0. Both the nodejs.org and the `actions/node-versions` downloads of 26.15.1 returned HTTP 403 in this sandbox. 26.15.1 is listed in the `actions/node-versions` manifest that setup-node resolves from. The assertion step under `bash -e` exits 1 on v24.24.0 and 0 when `node` reports v26.15.1.
  - **ShellCheck.** `shellcheck -S warning` over all 22 shell scripts: clean.
  - **Gitleaks** 8.30.1. `gitleaks dir .` and `gitleaks git` over the merge base to head (4 commits): no leaks.
  - **Semgrep** `p/default`. It reports 3 `github-actions-mutable-action-tag` findings, in `dependency-review.yml` and `semgrep.yml`. The same 3 findings appear on `origin/Develop`, and neither file is in this diff. The PR #32 Semgrep run passed with them, because CI's `semgrep ci` is diff-aware.
  - **Dependency Review.** The diff has no dependency manifest.
- **Not done:** the PR's CI result is not yet observed, Node 26.15.1 itself was not run, and BWK/macOS awk was not exercised.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
