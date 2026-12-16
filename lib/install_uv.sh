#!/bin/bash
# lib/install_uv.sh
#
# Pinned, verified install of uv beside Rust for every automated user
# (Deno migration, phase 0: Python for scripts, Rust for serious work).
#
# uv comes from the release wheel Astral publishes on PyPI. The wheel for
# this platform is downloaded over strict TLS, its SHA-256 is checked
# against lib/pinned_versions.sh, and only then are uv and uvx unpacked into
# the target directory. A mismatch installs nothing.
#
# The per-user ~/setup.sh heredocs embed this file's functions through
# grq_uv_setup_block, so the same code runs on every host (DRY).
#
# This file is intended to be sourced, not executed.

# grq_uv_wheel_pin <kernel> <machine>
# Prints "<url> <sha256>" of the pinned wheel for `uname -s` / `uname -m`,
# or returns 1 when no wheel is pinned for that platform.
grq_uv_wheel_pin() {
  case "$1-$2" in
    Linux-x86_64) echo "${UV_WHEEL_LINUX_X86_64_URL} ${UV_WHEEL_LINUX_X86_64_SHA256}" ;;
    Linux-aarch64 | Linux-arm64) echo "${UV_WHEEL_LINUX_AARCH64_URL} ${UV_WHEEL_LINUX_AARCH64_SHA256}" ;;
    Darwin-arm64) echo "${UV_WHEEL_MACOS_ARM64_URL} ${UV_WHEEL_MACOS_ARM64_SHA256}" ;;
    Darwin-x86_64) echo "${UV_WHEEL_MACOS_X86_64_URL} ${UV_WHEEL_MACOS_X86_64_SHA256}" ;;
    *)
      echo "ERROR: no uv wheel is pinned for $1 $2" >&2
      return 1
      ;;
  esac
}

# grq_install_uv <bin_dir>
# Installs the pinned uv (and uvx) into <bin_dir>. Does nothing when
# <bin_dir>/uv already reports UV_VERSION. Returns non-zero, having
# installed nothing, on any download or SHA-256 failure.
grq_install_uv() {
  local bin_dir="$1"
  local installed pin url expected actual tmp rc
  installed=$("${bin_dir}/uv" --version 2>/dev/null | awk '{print $2}')
  if [[ "$installed" == "$UV_VERSION" ]]; then
    echo "uv ${UV_VERSION} already installed"
    return 0
  fi
  pin=$(grq_uv_wheel_pin "$(uname -s)" "$(uname -m)") || return 1
  read -r url expected <<< "$pin"
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/grq-uv.XXXXXX") || return 1
  echo "Fetching $url"
  if ! curl --proto '=https' --tlsv1.2 -fsSL "$url" -o "$tmp/uv.whl"; then
    echo "ERROR: failed to download $url" >&2
    rm -rf "$tmp"
    return 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum "$tmp/uv.whl" | awk '{print $1}')
  else
    actual=$(shasum -a 256 "$tmp/uv.whl" | awk '{print $1}')
  fi
  if [[ "$actual" != "$expected" ]]; then
    echo "ERROR: SHA-256 mismatch for $url" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    rm -rf "$tmp"
    return 1
  fi
  rc=0
  unzip -q -j -o "$tmp/uv.whl" \
    "uv-${UV_VERSION}.data/scripts/uv" "uv-${UV_VERSION}.data/scripts/uvx" \
    -d "$tmp/bin" || rc=1
  if (( rc == 0 )); then
    mkdir -p "$bin_dir" \
      && install -m 0755 "$tmp/bin/uv" "$bin_dir/uv" \
      && install -m 0755 "$tmp/bin/uvx" "$bin_dir/uvx" || rc=1
  fi
  rm -rf "$tmp"
  if (( rc != 0 )); then
    echo "ERROR: could not unpack uv ${UV_VERSION} into ${bin_dir}" >&2
    return 1
  fi
  echo "uv ${UV_VERSION} installed in ${bin_dir}"
}

# grq_uv_setup_block
# Prints the bash a per-user ~/setup.sh runs to install uv: the pins from
# lib/pinned_versions.sh, the two functions above, and the install itself.
# The heredocs call it as $(grq_uv_setup_block), so its output lands in the
# generated script as written, with no further expansion.
grq_uv_setup_block() {
  local name
  echo "# Install uv beside Rust (pinned, verified; see lib/install_uv.sh)"
  for name in UV_VERSION \
      UV_WHEEL_LINUX_X86_64_URL UV_WHEEL_LINUX_X86_64_SHA256 \
      UV_WHEEL_LINUX_AARCH64_URL UV_WHEEL_LINUX_AARCH64_SHA256 \
      UV_WHEEL_MACOS_ARM64_URL UV_WHEEL_MACOS_ARM64_SHA256 \
      UV_WHEEL_MACOS_X86_64_URL UV_WHEEL_MACOS_X86_64_SHA256; do
    printf '%s=%q\n' "$name" "${!name}"
  done
  declare -f grq_uv_wheel_pin grq_install_uv
  cat <<'EOF'
if ! grq_install_uv "$HOME/.local/bin"; then
  echo "ERROR: uv install failed pinned SHA-256 verification — aborting." >&2
  exit 1
fi
export PATH="$HOME/.local/bin:$PATH"
UV_PATH_SNIPPET='export PATH="$HOME/.local/bin:$PATH"'
for profile in "$HOME/.zprofile" "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.bashrc" "$HOME/.profile"; do
  if [[ -f "$profile" ]] && ! grep -F "$UV_PATH_SNIPPET" "$profile" >/dev/null 2>&1; then
    echo "$UV_PATH_SNIPPET" >> "$profile"
  fi
done
EOF
}
