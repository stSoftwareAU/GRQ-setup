# GRQ-setup

Setup scripts for GRQ (ML Training) cluster nodes on macOS and Ubuntu.

## Initial Setup

1. [Create SSH key](https://docs.github.com/en/authentication/connecting-to-github-with-ssh)
2. `mkdir ~/src && cd ~/src`
3. `git clone git@github.com:stSoftwareAU/GRQ-setup.git`

---

## 🍎 macOS Setup (Primary)

### Automated Setup

Run the primary setup script to configure a Mac Mini cluster node:

```bash
~/src/GRQ-setup/MacOS/setup.sh <mode> <node_number> [ignored_password] [create_elephant]
```

**Parameters:**

- `mode`: `local` or `remote` - local mode sets static IP (`10.0.0.<node_number>`), remote mode uses DHCP
- `node_number`: The node number (e.g., 21) - sets hostname to `GRQ-21`
- `ignored_password`: **Deprecated (issue #18).** Retained as a positional slot for backwards CLI compatibility; the value is ignored. Each automated user now has its own random password generated in-script and stored in `/var/root/grq/passwords/<user>.secret` (root-owned, mode `0600`). Pass `""` to skip it positionally.
- `create_elephant`: Optional `true` to create elephant user for heavy lift tasks with large removable drives

**Examples:**

```bash
# Local setup with static IP (rocket and sloth only)
~/src/GRQ-setup/MacOS/setup.sh local 21 ""

# Local setup with elephant user for heavy disk tasks
~/src/GRQ-setup/MacOS/setup.sh local 21 "" true

# Remote setup using DHCP
~/src/GRQ-setup/MacOS/setup.sh remote 21 ""
```

**What the setup script does:**

- Sets hostname to `GRQ-<node_number>`
- Configures network:
  - **Local mode**: static IP (`10.0.0.<node_number>`) on primary interface, DHCP on secondary
  - **Remote mode**: DHCP on all interfaces
- Disables sleep and low power modes
- Enables automatic updates
- Configures core dumps (limited to save disk space)
- Installs `jq` (system-wide)
- Installs AWS CLI (system-wide)
- Creates automated users:
  - **rocket**: High performance automated user (high priority daemon)
  - **sloth**: Low priority automated user (low priority daemon)
  - **elephant**: (optional) Heavy lift automated user for large disk tasks
- Installs LaunchDaemon plists for each user:
  - Rocket: High CPU priority (`nice -20`)
  - Sloth: Low CPU priority (`nice 20`)
  - Elephant: Low CPU priority (`nice 20`) - supports removable drive home directories
- Creates per-user setup scripts (`~/setup.sh`) for SSH key generation and GRQ repository setup
- Enables Screen Sharing (Remote Management)

### Adding Users to Existing Machines

To add a user to an existing Mac setup (useful for users with home directories on removable drives):

```bash
~/src/GRQ-setup/MacOS/add-user.sh <username> <node_number> [ignored_password]
```

**Parameters:**

- `username`: The username to create/add (e.g., "elephant", "worker")
- `node_number`: The node number (e.g., 21)
- `ignored_password`: **Deprecated (issue #18).** Retained for backwards CLI compatibility; the value is ignored. The new user's password is generated in-script and stored at `/var/root/grq/passwords/<username>.secret` (root-owned, mode `0600`).

**Examples:**

```bash
# Add elephant user for heavy disk tasks
~/src/GRQ-setup/MacOS/add-user.sh elephant 21

# Add any other user
~/src/GRQ-setup/MacOS/add-user.sh worker 21
```

**What this script does:**

- Creates the user (or detects if they already exist)
- Reads the user's actual home directory (supports removable drives like `/Volumes/GRQ/Username`)
- Sets up the user's environment script (`~/setup.sh`)
- Installs and starts a LaunchDaemon that runs `<username>.sh` from the user's GRQ directory

**Note:** The daemon runs a script named after the user (e.g., `elephant.sh` for user "elephant", `worker.sh` for user "worker") from `$HOME/GRQ/`.

### Manual Tasks (One-time Setup)

After running `setup.sh`, you must manually enable SSH (Remote Login):

1. Open **System Settings → General → Sharing**
2. Enable **Remote Login**
3. If prompted, allow access for "All Users" (or restrict it to the users you prefer)

**Note:** On macOS Ventura/Sonoma and later, enabling Remote Login requires Full Disk Access privileges for Terminal (this is Apple's security feature). This manual step ensures that SSH is enabled correctly.

![image](https://github.com/user-attachments/assets/d6b039fc-2926-4999-bfa1-e9c7e67b60e8)

![image](https://github.com/user-attachments/assets/7c7d3348-fe7b-4e77-b1be-6fb2d1729b3d)

![image](https://github.com/user-attachments/assets/373f0363-392d-4a86-9aef-6ee4c707a013)

![image](https://github.com/user-attachments/assets/a9f51f59-926d-48cf-879b-3aa4250da6e5)

![image](https://github.com/user-attachments/assets/16b3e7f2-33b8-46d4-a3e1-bd2470116a76)

![image](https://github.com/user-attachments/assets/8bf357ca-841f-46bd-a4bd-877b3d4c526b)

### Remote Management & Apple ID Precautions

Each Mac is set up using your Apple ID but does not retain any personal services like Messages, iCloud Drive, or FaceTime. These should be disabled manually after initial setup:

1. Open **System Settings > Apple ID**
2. Sign out of Messages, FaceTime, and iCloud Drive
3. Disable Handoff, Continuity, and Apple Watch unlock

**Remote Access:**

- **Screen Sharing** is enabled and available through your Apple ID or local network
- If a password reset is needed, machines may be wiped and re-setup using `setup.sh`

These systems are designed to be **self-healing and ephemeral** — only syncing training data hourly.

---

## 🐧 Ubuntu Setup

### Automated Setup

Run the setup script to configure an Ubuntu server node:

```bash
~/src/GRQ-setup/Ubuntu/setup.sh <node_number> [ignored_password] [create_elephant]
```

**Parameters:**

- `node_number`: The node number (e.g., 21) - sets hostname to `GRQ-21`
- `ignored_password`: **Deprecated (issue #18).** Retained as a positional slot for backwards CLI compatibility; the value is ignored. Each automated user now has its own random password generated in-script and stored in `/var/lib/grq/passwords/<user>.secret` (root-owned, mode `0600`). Pass `""` to skip it positionally.
- `create_elephant`: Optional `true` to create elephant user for heavy lift tasks

**Examples:**

```bash
# Standard setup (rocket and sloth only)
~/src/GRQ-setup/Ubuntu/setup.sh 21

# Setup with elephant user
~/src/GRQ-setup/Ubuntu/setup.sh 21 "" true
```

**What the setup script does:**

- Sets hostname to `GRQ-<node_number>`
- Updates `/etc/hosts` with hostname entry
- Creates automated users:
  - **rocket**: High performance automated user (normal priority cron)
  - **sloth**: Low priority automated user (low priority cron with `nice`)
  - **elephant**: (optional) Heavy lift automated user (low priority cron with `nice`)
- Installs essential packages: `git`, `openssh-server`, `jq`, `curl`, `htop`, `unzip`, `cron`, `bc`, `rsync`, `build-essential`, `dnsutils`
- Sets timezone to `Australia/Sydney`
- Enables and starts SSH server
- Creates per-user crontabs with priority settings:
  - Rocket: Normal priority, runs every 5 minutes at :00, :05, :10, etc.
  - Sloth: Low priority (`nice -n19`), runs every 5 minutes at :02, :07, :12, etc. (offset by 2 minutes)
  - Elephant: Low priority (`nice -n19`), runs every 5 minutes at :04, :09, :14, etc. (offset by 4 minutes)
- Creates per-user setup scripts (`~/setup.sh`) for:
  - Deno installation
  - Rust installation
  - uv installation (pinned, for Python scripts)
  - SSH key generation
  - GRQ repository setup

**Note:** The machine uses DHCP for networking and relies on hardware-level power failure restart.

---

## Post-Setup Steps

After running either setup script, login as each automated user and run:

```bash
~/setup.sh
```

This will:

- Install Rust toolchain (macOS) or Deno and Rust (Ubuntu)
- Install uv into `~/.local/bin` (both), and rerunning it moves uv to the
  pinned release
- Generate SSH keys
- Configure git
- Clone the GRQ repository
- Set up environment variables

**Important:** You'll need to add the SSH public key to GitHub when prompted during the setup script execution.

---

## Supply-chain hardening for external installers

Every external installer this repository fetches at provisioning time is now
pinned to a specific commit SHA / version and SHA-256-verified before
execution (issue #16). The previous `curl ... | sh` pattern was vulnerable to
any transient compromise of the upstream installer or the TLS path — a single
attacker-controlled byte would run with full admin privileges on the GRQ node.

Pinned installers:

| Installer | Pinned by | Verified |
| --- | --- | --- |
| Homebrew (`Homebrew/install`) | commit SHA in URL | SHA-256 of `install.sh` |
| rustup (`sh.rustup.rs`) | SHA-256 of installer script | yes |
| Deno (`deno.land/install.sh`) | SHA-256 of installer script | yes |
| uv (release wheel on PyPI) | version and per-platform wheel URL | SHA-256 of the wheel, before unpacking ([`lib/install_uv.sh`](lib/install_uv.sh)) |

All pinned hashes live in [`lib/pinned_versions.sh`](lib/pinned_versions.sh)
and the verification helper in [`lib/verify_installer.sh`](lib/verify_installer.sh).
The per-user `~/setup.sh` scripts generated for `rocket` / `sloth` /
`elephant` carry an inline copy of the verifier so they remain self-contained
when the user has no checkout of `GRQ-setup`.

```mermaid
flowchart LR
    A[Setup script] --> B[Read pinned URL + SHA-256<br/>from lib/pinned_versions.sh]
    B --> C[curl --proto '=https' --tlsv1.2<br/>download to temp file]
    C --> D{Computed SHA-256<br/>matches pinned?}
    D -- no --> E[Delete temp file<br/>Abort with error]
    D -- yes --> F[Execute installer<br/>from temp file]
    F --> G[Remove temp file]
```

To refresh a pinned hash:

1. Read the upstream change (diff the new installer against the prior pinned version) and confirm it is benign.
2. Compute the new SHA-256: `curl -fsSL <URL> | shasum -a 256` (macOS) or `| sha256sum` (Linux).
3. Update the variable in `lib/pinned_versions.sh` in a PR alongside an audit summary. Never bump automatically.

---

## Per-account automated passwords

Earlier revisions accepted a single `<automated_password>` on the command
line and applied it verbatim to every automated user the script created
(`rocket`, `sloth`, optional `elephant`). Disclosure of that password
from any one channel — a leaked log line, a `chpasswd` argv observation,
a backup of one user's shell history, a brute-force against any one
account — handed the attacker every other automated account on the node
(issue #18).

The fix gives each automated user its own randomly generated password,
created in-script the first time the user is provisioned and persisted
in a root-owned `0600` file under a per-platform store:

| Platform | Password store path                     | Ownership    |
| -------- | --------------------------------------- | ------------ |
| macOS    | `/var/root/grq/passwords/<user>.secret` | `root:wheel` |
| Ubuntu   | `/var/lib/grq/passwords/<user>.secret`  | `root:root`  |

The store directory itself is mode `0700` so unprivileged users on the
host cannot enumerate which accounts have been provisioned. Passwords
are 32 random bytes from `openssl rand -base64`.

Reruns of the setup scripts are idempotent: an existing `.secret` file is
left alone. To rotate a user's password, delete that file as root and
rerun the setup script — a new random value will be generated and pushed
onto the account.

The shared `<automated_password>` positional argument is retained as a
no-op slot in the CLI so existing callers do not break; pass an empty
string (`""`) or any placeholder and a deprecation notice is printed.

```mermaid
flowchart LR
    A[Setup script] --> B[ensure_password_dir<br/>creates root-owned 0700 dir]
    B --> C{<user>.secret<br/>already exists?}
    C -- yes --> D[Read existing password]
    C -- no --> E[openssl rand -base64 32<br/>persist 0600 root-owned]
    E --> D
    D --> F[sysadminctl -addUser / chpasswd<br/>with per-user password]
```

The helper lives in [`lib/per_user_password.sh`](lib/per_user_password.sh)
and is sourced by every parent setup script.

---

## sysadminctl password handling without argv exposure

Even with per-user random passwords (above), the macOS provisioning path
had a second leak: `sudo sysadminctl -addUser ... -password "$pw" ...`
and `sudo sysadminctl -resetPasswordFor ... -newPassword "$pw" ...` bake
the password into the spawned process's argv vector. On macOS and Linux
the full argv of every running process is readable by every local user
via `ps -ef`, `/proc/<pid>/cmdline`, `ps -o command`, and on macOS
`proc_pidinfo(PROC_PIDARGS)`. A single race-window observation by any
unprivileged local process during provisioning was sufficient to capture
the cleartext password (issue #15).

The fix introduces [`lib/grq_sysadm.sh`](lib/grq_sysadm.sh), a small
root-only helper that drives `sysadminctl` in interactive mode
(`-password -` / `-newPassword -`). It allocates a pty via
`/usr/bin/expect`, spawns sysadminctl, then sends the password over the
pty when the prompt appears. The password is read directly from the
root-owned `0600` file at `/var/root/grq/passwords/<user>.secret` and
is never on the argv of any process the parent script spawns.

```mermaid
sequenceDiagram
    participant Parent as MacOS/setup.sh (admin)
    participant Sudo as sudo grq_sysadm.sh (root)
    participant Expect as expect (pty)
    participant Sysadm as sysadminctl

    Parent->>Parent: ensure_user_password(rocket)
    Note over Parent: persists /var/root/grq/passwords/rocket.secret 0600
    Parent->>Sudo: --password-file <path> add USERNAME ...
    Sudo->>Sudo: read password from 0600 file
    Sudo->>Expect: spawn sysadminctl ... -password -
    Expect->>Sysadm: argv: [..., "-password", "-", ...]
    Sysadm-->>Expect: "Password:" prompt on pty
    Expect->>Sysadm: write password to pty
    Sysadm-->>Sudo: exit status
    Sudo-->>Parent: propagated status
```

The helper rejects password files that are not mode `0600`, and refuses
to run unless the EUID is 0 (so it cannot be tricked into reading an
arbitrary file as an unprivileged user). The Ubuntu path is unaffected:
`echo "$user:$pw" | sudo chpasswd` already feeds chpasswd via stdin, so
the password never reaches chpasswd's argv, and the parent script no
longer accepts the password as `$2` (issue #18).

To verify locally that no password leaks via argv during provisioning,
run `bash tests/sysadm_argv_test.sh` — its functional test mocks
`sysadminctl`, records the mock's argv, and asserts the secret only
appears in the pty-delivered prompt response.

---

## SSH host-key pinning for the admin LAN

Every provisioned node bootstraps onto the GRQ admin LAN by SSHing to
`10.0.0.11` and `10.0.0.89`. Earlier revisions accepted the host key on first
connection via TOFU — an attacker who ARP-spoofed those addresses on the
`10.0.0.0/24` subnet could intercept the bootstrap (issue #17).

The fix pre-distributes a verified host-key list in
[`lib/admin_known_hosts`](lib/admin_known_hosts). Each parent setup script
copies it to `/etc/ssh/ssh_known_hosts` (root-owned, `0644`), and the
generated per-user `~/setup.sh` calls `ssh-copy-id` and `ssh` with:

```bash
-o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/ssh/ssh_known_hosts
```

The `-f` flag was also dropped from `ssh-copy-id` so any future host-key
change is surfaced as an error instead of silently overwriting the pin.

### Populating `lib/admin_known_hosts` (one-time, by the admin)

1. From the admin console you physically trust, run on each admin host:

   ```bash
   for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$f"; done
   ```

   Record each printed **fingerprint** out of band (paper, sealed channel).

2. From a trusted machine on the LAN, run:

   ```bash
   ssh-keyscan -t ed25519,rsa 10.0.0.11 10.0.0.89
   ```

   Pipe the output through `ssh-keygen -lf -` and compare each fingerprint
   against the value recorded in step 1.

3. Only if every fingerprint matches, paste the `ssh-keyscan` output into
   `lib/admin_known_hosts`, replacing the placeholder lines. Commit the
   change in a dedicated PR with an audit summary in the body.

A mismatch is a potential MITM. Stop, investigate the admin hosts, and
do not re-pin until the discrepancy is explained.

---

## Input validation for provisioning arguments

`MacOS/setup.sh`, `MacOS/add-user.sh`, and `Ubuntu/setup.sh` accept
operator-supplied values (`$USERNAME`, `$NODE_NUMBER`) that are
interpolated into root-owned LaunchDaemon plist paths, plist XML
bodies, and crontab fragments. Without validation, an unattended
provisioning wrapper that sources these values from a config file or
remote API could be coerced into:

- writing a root-owned file at an attacker-chosen location via path
  traversal in `$USERNAME` (e.g. `../../etc/cron.d/x`), or
- smuggling XML fragments into the plist body and overriding the
  daemon's effective UID at next boot.

[`lib/input_validation.sh`](lib/input_validation.sh) (issue #19) is
sourced by every parent setup script and provides:

- `validate_username` — fail-closed allowlist regex
  (`^[a-z_][a-z0-9_-]{0,31}$`).
- `validate_node_number` — numeric and bounded.
- `xml_escape` — round-trip-safe escape for any value embedded in
  plist XML.

Each helper exits 1 with a clear `Invalid …` message on bad input
**before** any `sudo` invocation, so a malformed argument can never
reach a privileged side effect. Coverage lives in
[`tests/input_validation_test.sh`](tests/input_validation_test.sh).

---

## Development & testing

### Local quality gate

`./quality.sh` runs the full local quality gate. Every step redirects
stdin from `/dev/null` so the gate cannot hang on an unattended
worker.

```bash
./quality.sh < /dev/null
```

The gate runs, in order:

1. `bash -n` syntax check on every shell source under `MacOS/`,
   `Ubuntu/`, `lib/`, `tests/`, and `quality.sh`.
2. `shellcheck --severity=error` over the production scripts
   (skipped with a notice if shellcheck is not installed).
3. `markdownlint-cli2` against every `*.md` file using
   [`.markdownlint-cli2.jsonc`](.markdownlint-cli2.jsonc)
   (skipped with a notice if not installed).
4. The unit-test suite under [`tests/`](tests/).

Install the optional linters with:

```bash
brew install shellcheck                 # macOS
sudo apt-get install -y shellcheck      # Ubuntu
npm install -g markdownlint-cli2        # both
```

### Test suite

The [`tests/`](tests/) directory holds the bash unit tests that
back each hardened helper. Run an individual test directly:

```bash
bash tests/per_user_password_test.sh < /dev/null
```

| Test file | Covers |
| --- | --- |
| `verify_installer_test.sh` | Pinned-installer SHA-256 verification (issue #16) |
| `pinned_versions.sh` (via above) | Pinned URL / hash table |
| `per_user_password_test.sh` | Per-user random passwords (issue #18) |
| `sysadm_argv_test.sh` | `sysadminctl` argv leak prevention (issue #15) |
| `ssh_tofu_test.sh` | SSH host-key pinning on the admin LAN (issue #17) |
| `input_validation_test.sh` | Username / node-number / XML-escape validators (issue #19) |
| `generated_user_setup_test.sh` | Per-user `~/setup.sh` heredoc rendering |
| `install_uv_test.sh` | Pinned uv install and its block in every per-user `~/setup.sh` |
| `heredoc_render_test.sh` | Heredoc-driven config rendering |
| `shellcheck_workflow_test.sh` | CI ShellCheck workflow shape |
| `quality_workflow_test.sh` | CI quality-gate workflow shape; `quality.sh` runs every test file and fails when one fails (issue #41) |
| `readme_documentation_test.sh` | This documentation contract (issue #27) |
| `node_runtime_pin_test.sh` | Exact patched Node pin and runtime assertion on every `actions/setup-node` step (issue #34) |
| `markdown_lint_workflow_test.sh` | Every workflow: `set -euo pipefail` on multi-line `run:` blocks, action and image pins, checkout credentials, milestone branches, no Semgrep token; plus the markdownlint-cli2 install pin in `markdown-lint.yml` (issues #36, #40) |

### Continuous integration

The workflows under [`.github/workflows/`](.github/workflows/) run on
every pull request. Each third-party action is pinned to a 40-character
commit SHA so a hijacked tag cannot exfiltrate CI secrets. The Semgrep
container image is pinned to a sha256 digest. Branch filters list
`milestone/**` because `*` does not match `/`.

| Workflow | Enforces |
| --- | --- |
| `quality.yml` | `./quality.sh`: the `bash -n` checks, ShellCheck errors and every test under `tests/` |
| `shellcheck.yml` | ShellCheck warning-level lint over every shell script |
| `markdown-lint.yml` | `markdownlint-cli2` 0.25.0 on Markdown sources, on Node 26.15.1 asserted before anything is installed |
| `gitleaks.yml` | Secret detection in the PR diff |
| `semgrep.yml` | Static analysis via `semgrep ci` with the `p/default` rules |
| `dependency-review.yml` | Vulnerable-dependency review for the PR |

`quality.yml` runs this same `./quality.sh`, so a failing test fails the
pull request check. That job does not install `markdownlint-cli2`, so the
gate skips it there and `markdown-lint.yml` runs it instead. Secret,
static-analysis and dependency scans run only in CI. If the local gate
passes with both optional linters installed, the shell, Markdown and test
checks should pass in CI too.

```mermaid
flowchart LR
    Dev[Developer] --> Q[./quality.sh]
    Q --> S[bash -n + shellcheck + markdownlint + tests/]
    S -->|all green| Push[git push]
    Push --> CI[GitHub Actions]
    CI --> QG[quality.yml]
    CI --> SC[shellcheck.yml]
    CI --> ML[markdown-lint.yml]
    CI --> GL[gitleaks.yml]
    CI --> SG[semgrep.yml]
    CI --> DR[dependency-review.yml]
    QG & SC & ML & GL & SG & DR -->|all green| Merge[Merge to Develop]
```

### PR summary archive

Every PR ships with a summary file at
`docs/archive/pr-summaries/pr-summary-<issue>.md` (the canonical home
per Issue #2173). The archive directory is the single source of truth —
do not leave summaries scattered in `docs/` root.
