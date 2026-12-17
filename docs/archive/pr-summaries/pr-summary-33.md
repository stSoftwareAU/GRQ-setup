## Summary

Every automated user's `~/setup.sh` now installs uv beside Rust (Deno
migration, phase 0). [`lib/install_uv.sh`](../../../lib/install_uv.sh)
downloads the uv release wheel from PyPI for this platform, checks its
SHA-256 against [`lib/pinned_versions.sh`](../../../lib/pinned_versions.sh)
(uv 0.13.14), and unpacks `uv` and `uvx` into `~/.local/bin`. A mismatch
installs nothing. The three per-user heredocs embed the same block through
`$(grq_uv_setup_block)`.

## Evidence

`bash tests/install_uv_test.sh`:

```text
Pass: 35  Fail: 0
```

ShellCheck at warning level is clean on every changed script.

```mermaid
flowchart LR
    A[~/setup.sh] --> B{~/.local/bin/uv is the pinned version?}
    B -- yes --> Z[Skip]
    B -- no --> C[Pick wheel for uname -s / -m]
    C --> D[curl over strict TLS]
    D --> E{SHA-256 matches pin?}
    E -- no --> F[Abort, install nothing]
    E -- yes --> G[Unpack uv and uvx into ~/.local/bin]
```
