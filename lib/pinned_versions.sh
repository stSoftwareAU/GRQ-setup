#!/bin/bash
# lib/pinned_versions.sh
#
# Pinned commit SHAs and SHA-256 hashes for every external installer this
# repository pulls in at provisioning time. See issue #16.
#
# Each hash is a deliberate, human-reviewed trust decision. To refresh:
#
#   1. Read the upstream change (diff the new installer against the prior
#      pinned version). Confirm the changes are benign.
#   2. Compute the new SHA-256:
#         curl -fsSL <URL> | shasum -a 256        # macOS
#         curl -fsSL <URL> | sha256sum            # Linux
#   3. Bump the variable below in the same PR as the audit summary.
#
# Never bump these hashes automatically. Treat any mismatch detected by the
# verifier as a fail-closed event: investigate before re-running.
#
# This file is intended to be sourced, not executed. shellcheck-disable for
# SC2034 below: every variable is consumed by setup scripts that source us.
# shellcheck disable=SC2034

# --- Homebrew installer ------------------------------------------------------
# Pinned to a specific commit on Homebrew/install. The previous version of
# MacOS/setup.sh fetched HEAD, which made the install vulnerable to any
# transient compromise of the Homebrew/install repository.
HOMEBREW_INSTALL_SHA="5753984d1eb214c40e86489416be2d38972f836a"
HOMEBREW_INSTALL_URL="https://raw.githubusercontent.com/Homebrew/install/${HOMEBREW_INSTALL_SHA}/install.sh"
HOMEBREW_INSTALL_SHA256="f3e91784ffeda32bc397de7acc1154724cc47522a459c9ac656cca176eeba457"

# --- rustup installer --------------------------------------------------------
# The canonical https://sh.rustup.rs/ endpoint redirects to
# https://static.rust-lang.org/rustup/rustup-init.sh. There is no
# per-version commit SHA in the URL, so we pin by SHA-256 of the script
# itself. Bump deliberately when rustup ships a new installer.
RUSTUP_INSTALL_URL="https://sh.rustup.rs"
RUSTUP_INSTALL_SHA256="6c30b75a75b28a96fd913a037c8581b580080b6ee9b8169a3c0feb1af7fe8caf"

# --- Deno installer ----------------------------------------------------------
# https://deno.land/install.sh is a small bootstrapper. Pin by SHA-256 of the
# script and refresh deliberately when Deno publishes a new installer.
DENO_INSTALL_URL="https://deno.land/install.sh"
DENO_INSTALL_SHA256="83f19ea13f6d7884f4dc0e2f92e7e08e7589204138d9b6edfcd53c3f07b3273b"

# --- uv (Python package and project manager) --------------------------------
# Installed beside Rust for every automated user (Deno migration, phase 0).
# Pinned to the release wheels Astral publishes on PyPI: each wheel carries
# the uv binary at uv-<version>.data/scripts/uv, and PyPI publishes each
# file's SHA-256. lib/install_uv.sh downloads the wheel for this platform,
# verifies it, and unpacks uv and uvx into ~/.local/bin.
#
# To refresh: pick a release that has been out for about a week, read its
# changelog, and copy the four wheel URLs and SHA-256 digests from
# https://pypi.org/pypi/uv/<version>/json (the "urls" list). Confirm each
# digest with `sha256sum` on the downloaded wheel before committing.
UV_VERSION="0.13.14"
UV_WHEEL_LINUX_X86_64_URL="https://files.pythonhosted.org/packages/fa/b1/e01d6b8b1941530c1cac5553cbcfd3d28715afb18438032b7fe6a87f8dda/uv-0.13.14-py3-none-manylinux2014_x86_64.manylinux_2_17_x86_64.whl"
UV_WHEEL_LINUX_X86_64_SHA256="85c4e2d5f0523ada5960ac12795462083e0b5a28a32498637563704d7bff4632"
UV_WHEEL_LINUX_AARCH64_URL="https://files.pythonhosted.org/packages/10/56/4bd857dbb0509bccddf45c0ea741ed68e3b9614e45bb1ff4f15722e071f4/uv-0.13.14-py3-none-manylinux2014_aarch64.manylinux_2_17_aarch64.musllinux_1_1_aarch64.whl"
UV_WHEEL_LINUX_AARCH64_SHA256="98ca7cfb83b47c85dd565ff4f208d35abdfaca98c62ed71a49262108ee51b63d"
UV_WHEEL_MACOS_ARM64_URL="https://files.pythonhosted.org/packages/3c/46/3e8d0ee7ebe23c7740e15950e8c9c8af77e6cdd9c03a477ee666fa243aef/uv-0.13.14-py3-none-macosx_11_0_arm64.whl"
UV_WHEEL_MACOS_ARM64_SHA256="a1d70549ff14511278c6617326c3e19e4e27c4715c0573bdcb2e672f119cbda0"
UV_WHEEL_MACOS_X86_64_URL="https://files.pythonhosted.org/packages/d4/18/aacd4170df00d086321b38be9d780ce630101f5a78ec586e2fd23bb5fc9b/uv-0.13.14-py3-none-macosx_10_12_x86_64.whl"
UV_WHEEL_MACOS_X86_64_SHA256="4e5768e68ca3eabea1be2b44d19e0c0d5cf8336b27399da18f787dcc7ecd8563"
