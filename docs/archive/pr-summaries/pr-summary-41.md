## Summary

Pull requests now run `./quality.sh`, and with it every test under `tests/`. Closes #41.

- New workflow `.github/workflows/quality.yml` runs `./quality.sh < /dev/null` on pull requests, including those into `milestone/**` branches. The checkout action is pinned to a commit SHA, permissions are `contents: read`, and `persist-credentials` is `false`.
- New test `tests/quality_workflow_test.sh`, registered in `quality.sh`, guards the workflow and the gate it runs.
- The README no longer calls `quality.sh` a strict subset of CI. It says what `quality.yml` runs and what only the other workflows run. The CI table, test table and diagram are updated.

## Spec

### Intent and Rationale

- The workflow calls `quality.sh` rather than listing tests again, so the gate and CI cannot drift apart.

### Essential Design Decisions

- The test compares the whole workflow with one expected shape, ignoring comments, blank lines and which checkout SHA is pinned. Any other edit is refused, so a deliberate change to `quality.yml` must also change the test.
- `markdownlint-cli2` is not installed in the new job. The gate skips it there, and `markdown-lint.yml` already runs it at a pinned version.
- The checkout pin is the v7.0.1 SHA that `gitleaks.yml` already uses, resolved again in this run.
- The new checks are in their own test file because open PR #42 is rewriting `tests/markdown_lint_workflow_test.sh`.

### Undiscoverable Facts

- Intent revalidation: review — reviewed Develop@1a498cbf458d — since 2026-12-23T21:58:29Z (issue opened) — 1 overlapping, 0 cited by an owner, 0 delivered by this issue — INCOMPLETE: the five workflow files are named without a directory, so they were not checked. Classification: **actionable**. All five were read at the head and none runs `quality.sh` or `tests/`. The overlapping commit (#39) only registers another test and does not deliver this issue.
- GitHub's API lists no rules for `Develop`, and no branch protection was found. The new check therefore turns red on a broken test, but GitHub does not block the merge.
- Owner step: to block such merges, make the `quality` check required in a repository ruleset.

## Evidence

CI and shell change only, so no screenshot.

```mermaid
flowchart LR
    PR[Pull request] --> QY[quality.yml]
    QY --> QS[./quality.sh]
    QS --> T[every tests/*_test.sh]
    T -->|any failure| Red[check fails]
```

The command was read out of `quality.yml` and run in a clean shallow clone, with a minimal environment and no `markdownlint-cli2`:

| Clone | Exit code | Result |
| --- | --- | --- |
| Unchanged | 0 | `all quality checks passed` |
| `lib/per_user_password.sh` writing mode 644 | 1 | `FAIL: per_user_password_test.sh` |

- #41: No CI workflow runs the tests/ suite, although the README calls quality.sh a strict subset of CI

## Test Plan

- `tests/quality_workflow_test.sh` (new): 35 passed. It was run before the workflow and its `quality.sh` entry existed, and failed on the missing workflow file and on itself not being run by the gate.
  - Workflow: the real file, a different pinned SHA and extra comments are accepted. Fifteen edits are refused, including `|| true`, `continue-on-error`, `if: false`, a dropped `milestone/**`, write permission and a tag pin. A missing file is refused too.
  - Gate: a copy of `quality.sh` runs against stub tests. It must run every test file exactly once, and must fail and name the file when any one of them fails.
- `./quality.sh < /dev/null`: passed, with `shellcheck` 0.11.0 and `markdownlint-cli2` 0.25.0 installed.
- `actionlint .github/workflows/quality.yml`: no findings.
- No existing test was edited.

Not checked:

- The workflow has not run on GitHub yet. Its first run is on this pull request.
- GitHub's Ubuntu 24.04 image ships `shellcheck` 0.9.0. That version could not be downloaded here, so only 0.11.0 was tried.
- The `expect`-driven part of `tests/sysadm_argv_test.sh` was skipped here because `expect` is not installed. The runner image's software list does not include it either, so expect the same skip in CI.
- The new test was not run on macOS or bash 3.2.
