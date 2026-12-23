## Summary

`./quality.sh` failed on Linux hosts with bash 5.2 and GNU coreutils. Closes #35.

- `xml_escape` in `lib/input_validation.sh` now switches off bash 5.2's
  `patsub_replacement`, so `<tag>` escapes to `&lt;tag&gt;` again.
- The file-mode check in `tests/per_user_password_test.sh` tries GNU
  `stat -c` before BSD `stat -f`.
- `lib/grq_sysadm.sh` had a copy of the same `stat` line and gets the same
  fix. On GNU coreutils it refused a valid `0600` password file.

## Spec

### Intent and Rationale

- Bash 5.2 expands `&` in a replacement to the matched text, which left raw
  `<`, `>` and quotes in values meant for plist XML.
- GNU `stat -f '%Lp' FILE` prints filesystem status for `FILE` to stdout and
  then exits 1, because it reads `%Lp` as a missing file. The fallback's `600`
  was appended to that text. The issue says it exits 0; the symptom and the fix
  are the same.

### Essential Design Decisions

- The fix uses the issue's alternative, `shopt -u patsub_replacement`, not its
  first suggestion of `"${s//</\&lt;}"`. Bash 4.2 and older keep that backslash
  and produce `\&lt;`. macOS ships bash 3.2, and every caller of `xml_escape` is
  a macOS script.
- `xml_escape` runs in a subshell, so the caller's shell option is not changed.
- `lib/grq_sysadm.sh` is not named in the issue. It is included because it is a
  copy of the defective line, and it breaks the gate on a GNU host that has
  `expect` installed.

### Undiscoverable Facts

- Intent revalidation: review — reviewed Develop@b150d5dca9d8 — since
  2026-12-22T07:30:51Z (issue opened) — 1 overlapping, 0 cited by an owner, 0
  delivered by this issue — INCOMPLETE: `markdown-lint.yml` is named without a
  directory and is not a file at the root of Develop, so it was not checked.
  Classification: **actionable**. `b150d5d` (#37) only registers a new test in
  `quality.sh`. It is also the only commit since then to touch
  `.github/workflows/markdown-lint.yml`, and the repository has no `INTENT.md`.
- No bash 3.2 binary was available. Its behaviour was checked on bash 5.2.37
  with `BASH_COMPAT=3.2` and `patsub_replacement` off. The BSD `stat` order was
  not run on macOS.

## Evidence

Shell-only change, so no screenshot. All results are from bash 5.2.37 with GNU
coreutils.

| Test file | Before the fix | After |
| --- | --- | --- |
| `tests/input_validation_test.sh` | 4 `xml_escape` failures | 55 passed |
| `tests/per_user_password_test.sh` | 1 failure (mode 600) | 28 passed |
| `tests/sysadm_argv_test.sh` | 2 failures (new mode cases) | 16 passed |

`./quality.sh < /dev/null` finished with `all quality checks passed`.

## Test Plan

- `tests/input_validation_test.sh`: the four existing `xml_escape` tests that
  failed now pass, unedited. A new test runs `xml_escape` under bash 3.2
  replacement semantics. It passes on the old code too, because it guards
  macOS: it was seen to fail against the `\&` form.
- `tests/per_user_password_test.sh`: only the way the mode is read changed. The
  assertion that the file is mode `600` is the same.
- `tests/sysadm_argv_test.sh`: new cases, which do not need `expect`, check that
  a `0600` file passes the mode guard and a `0644` file is refused with
  `must be mode 0600 (got 644)`. Both failed before the fix.
- Not run here: the `expect`-driven part of `tests/sysadm_argv_test.sh`, which
  skips because `expect` is not installed.
