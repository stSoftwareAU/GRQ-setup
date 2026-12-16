## Summary

CI now installs exactly Deno 2.9.9, read from a new `.deno-version` file
at the repo root, instead of `deno-version: v2.x` (whatever the newest
Deno 2.x is on the day). This is phase 0 ("freeze") of the Deno
migration: CI and hosts read the same one-line file, so moving to a new
Deno is a one-line change.

The only `setup-deno` step, in `.github/workflows/markdown-lint.yml`,
now uses `deno-version-file: .deno-version`. Its SHA pin and comment are
unchanged, and it runs after `actions/checkout`. It only runs when
`worker/deno/mod.ts` exists, which it does not in this repo today.

## Evidence

The new test failed before the change (3 of 5 assertions) and passes
after it:

```text
  ok   - .deno-version holds one exact Deno 2.9.x version
  ok   - .deno-version is not git-ignored
  ok   - at least one denoland/setup-deno step found
  ok   - every setup-deno step uses deno-version-file: .deno-version
  ok   - no setup-deno step sets deno-version

deno_version_pin_test.sh: 5 passed, 0 failed
```

## Test Plan

- Added `tests/deno_version_pin_test.sh`, wired into `quality.sh` and
  its `bash -n` sweep.
- Ran `./quality.sh < /dev/null` on Linux. The new test passes.
  `per_user_password_test.sh` and `input_validation_test.sh` fail the
  same way on `Develop` without this change (they assume macOS `stat`
  and bash behaviour), so those failures are not from this PR.
