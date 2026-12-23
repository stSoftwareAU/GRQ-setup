# PR Summary — Issue #36: Strict mode in `markdown-lint.yml`

## Summary

The multi-line `run:` block in `.github/workflows/markdown-lint.yml` now opens with `set -euo pipefail`, which clears the one finding the issue carries. Closes #36.

The fleet's file-scoped workflow checks reported three more findings in the same file. They are fixed here too, one line of configuration each:

- `actions/checkout` sets `persist-credentials: false`.
- The `pull_request` filter also matches `milestone/**`.
- `markdownlint-cli2` is installed at exactly 0.25.0.

`tests/markdown_lint_workflow_test.sh` is new, checks all four, and runs from `./quality.sh`. The README test and CI tables are updated.

## Spec

### Intent and Rationale

- The finding made the fleet's quality gate fail on unrelated PRs. Fixing the file removes it from the baseline.
- The other three findings are in scope because the run's instructions hold any workflow file a PR changes to zero file-scoped findings.

### Essential Design Decisions

- **Only `markdown-lint.yml` changes.** The same checks report findings in `dependency-review.yml`, `semgrep.yml` and `shellcheck.yml`. The issue does not name those files, so they are untouched.
- **Strict-mode rule.** The test checks every workflow and matches the fleet's rule: a block with a single command is exempt. It is stricter for folded, continued and flow-style `run:` values, which it refuses.
- **Exact forms.** The milestone filter and the npm install line must match one exact form, so a reformatted line fails the test instead of passing unread. A version bump needs only the workflow and the README row.

### Undiscoverable Facts

- Intent revalidation: review — reviewed Develop@b150d5dca9d8 — since 2026-12-22T07:41:39Z (issue opened) — 1 overlapping, 0 cited by an owner, 0 delivered by this issue. Classification: **actionable**. The overlapping commit (#37) pinned Node in this file and did not touch the reported block.
- `markdownlint-cli2` 0.25.0 was published on 2026-12-18, so it is outside the 24-hour release-age window. It is the version the unpinned install selected on 2026-12-23.
- `./quality.sh` still fails on this branch, on five assertions that also fail on `Develop`. They are issue #35, fixed in the open PR #38 (see Test Plan).

## Evidence

This is a CI-only change with no UI.

- **Fleet checks.** `worker/deno/lib/workflow_file_checks.ts` from stSoftwareAU/VibeCoder, run on this repository, reported four findings in `markdown-lint.yml` before the change and none after.
- **Detect step.** The edited script was run directly with `bash -e`. It wrote `present=false` without `worker/deno/mod.ts` and `present=true` with it, as the step is meant to.
- **Issue numbers this diff cites:** #36: Pre-existing quality-gate failures: stSoftwareAU/GRQ-setup.

## Test Plan

- **Added `tests/markdown_lint_workflow_test.sh`:** 35 passed, 0 failed. It covers the real workflows, 17 mutations of the real file that must each give exactly one named finding, accepted and refused `run:` shapes, and unreadable paths.
- **Red before the fix.** On the unfixed workflow the real-file cases failed with the four findings: line 32 strict mode, line 17 checkout credentials, line 25 unpinned install, and the milestone filter.
- **Strict-mode corpus comparison with the fleet scanner** (one-off, not committed). Both reported the same lines every time, so no false positives or negatives against it:

  | Workflows | This test | Fleet scanner |
  | --- | --- | --- |
  | This repository, at head | 0 | 0 |
  | VibeCoder, 16 files | 0 | 0 |
  | VibeCoder, strict lines removed | 82 | 82 |
  | `markdown-lint.yml` on the base branch | 1 | 1 |

- **Full gate, `./quality.sh < /dev/null`: failed**, on one assertion in `tests/per_user_password_test.sh` and four in `tests/input_validation_test.sh`. Every other step passed.
  - The same five assertions fail on `Develop` at b150d5d.
  - With the code and test files from PR #38 added to this branch in a throwaway clone, the full gate passed.
- `actionlint` on `markdown-lint.yml` and `shellcheck --severity=warning` on the new test reported nothing.
- No existing test was edited.
- **Not checked:** the workflow has not run on GitHub yet, and the new test has not been run on macOS.
