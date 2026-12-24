# PR Summary — Issue #40: Pin the Semgrep and Dependency Review workflows

## Summary

The Semgrep and Dependency Review workflows now run only pinned code, and ShellCheck, Semgrep and Dependency Review now run on pull requests into `milestone/<slug>` branches. Closes #40.

- **Pins.** `dependency-review.yml` and `semgrep.yml` pin their actions to commit SHAs. The Semgrep image is pinned to a digest.
- **Milestone branches.** All three `pull_request` filters also list `milestone/**`.
- **Credentials.** Every checkout in the three files sets `persist-credentials: false`.
- **Semgrep token removed.** `semgrep.yml` no longer passes `SEMGREP_APP_TOKEN`. The issue did not ask for this; see Essential Design Decisions.

`tests/markdown_lint_workflow_test.sh` now checks these rules on every workflow. The README's test table and CI section are updated.

## Spec

### Intent and Rationale

- A moved tag or image could change the code CI runs with no commit here, and pull requests into milestone branches got none of the three checks.
- Three of the rules already existed in the test, but only for `markdown-lint.yml`. They moved into one checker that runs on every workflow, so there is no second copy.

### Essential Design Decisions

- **Pinned, not upgraded.** The SHAs are what the `v4` tags resolve to today: checkout v4.4.0 and dependency-review-action v4.9.0. `gitleaks.yml` stays on checkout v7.0.1.
- **The token had to go.** With `SEMGREP_APP_TOKEN` set, `semgrep ci --config p/default` prints an error, scans nothing and exits 0, so the check would pass without scanning. Seen locally on Semgrep 1.190.0 with a dummy token. The fleet's workflow rules also refuse the pair.
- **Tag beside the digest.** The image keeps `:1.190.0` so update tooling can find a newer release.
- **Exact forms.** The checker refuses `pull_request` settings it does not recognise. Having no branch filter is accepted, because GitHub then runs on every base branch, as `gitleaks.yml` does.

### Undiscoverable Facts

- Intent revalidation: unverified — reviewed Develop@1a498cbf458d — since 2026-12-23T20:54:00Z (issue opened). The worker's check was incomplete, so the commits were listed by hand: only #38 and #39 landed since, and neither touched the three workflows. There is no `INTENT.md`. Classification: **actionable**.
- Docker Hub is blocked from the build container, so the digest was not read from the registry in this run. It comes from stSoftwareAU/VibeCoder's `docs/audits/container-refresh-6017.json`, which records it for 1.190.0. That repository's Semgrep job passed on the same pin on 2026-12-24.
- Semgrep 1.190.0 was published on 2026-12-17, outside the 24-hour release-age window.
- This repository has no Actions secrets of its own. Whether an organisation secret supplied the token could not be checked.

## Evidence

This is a CI-only change with no UI.

- **Fleet checks.** `worker/deno/lib/workflow_file_checks.ts` from stSoftwareAU/VibeCoder reported seven findings in these three files before the change, and none in any workflow after.
- **SHAs.** Both were resolved in this run with `gh api repos/<owner>/<repo>/commits/v4`, and match the v4.4.0 and v4.9.0 tags.
- `actionlint` on all five workflows reported nothing.
- **Issue numbers this diff cites:**
  - #36: Pre-existing quality-gate failures: stSoftwareAU/GRQ-setup
  - #40: Semgrep and Dependency Review workflows use mutable action tags, and three PR workflows skip milestone branches

## Test Plan

- **`tests/markdown_lint_workflow_test.sh`: 75 passed, 0 failed.** The new `check_hardening` covers action pins, image pins, checkout credentials, the milestone filter and the Semgrep token, on every workflow.
- **Red before the fix.** Against the `Develop` copies it reports 11 findings: four in `dependency-review.yml`, five in `semgrep.yml` and two in `shellcheck.yml`. `gitleaks.yml` and `markdown-lint.yml` were already clean.
- **Edited tests.** No case was removed and no expected message changed. Seven `markdown-lint.yml` cases (three credential, two milestone, missing checkout, missing trigger) now call `check_hardening`, which took over those rules.
- **Two rules relaxed.** A `pull_request` trigger with no branch filter, and `persist-credentials: false` with a trailing comment, used to be refused. Both are correct, so both are now accepted, each with its own fixture.
- **Variants covered.** Short and long SHAs, quoted values, a value on the next line, flow style, quoted keys, `container:` shorthand, block-list branches and `branches-ignore`. Accepted look-alikes include local actions, trailing version comments and commented-out lines.
- **Comparison with the fleet scanner** (one-off, not committed) on 166 workflow files from the fleet's local checkouts:
  - It missed none of the scanner's action-pin or credential findings, and both flagged 18 token uses.
  - It reported nine more unpinned actions, all real.
  - It reported 21 more checkouts, all in jobs that run git commands such as push or fetch, which the scanner exempts. This test has no such exemption; no checkout here needs one.
  - It had one false positive, a job output named `image` in another repository.
- **Full gate, `./quality.sh < /dev/null`: passed.**
- **Not checked:** the changed workflows have not run on GitHub yet, and the test has not been run on macOS.

### PR #42 review follow-up

- **Approval of #40:** the review of `5063e1c6b` asked for a trusted person to
  approve the issue. `work-on` was added to #40 from the `nleck` account on
  24 December 2026, with the account holder's approval. No code or test changed
  in this update.
- **The changed workflows**, listed above as not yet run on GitHub: they ran at that
  commit, and all seven checks passed.
