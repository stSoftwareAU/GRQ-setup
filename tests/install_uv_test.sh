#!/bin/bash
# Tests for lib/install_uv.sh: the pinned uv install every automated user's
# ~/setup.sh runs beside Rust (Deno migration, phase 0).
#
# Nothing here touches the network or the real ~/.local/bin: curl is replaced
# by a stub on PATH that serves a fixture wheel, and HOME is a temp dir.

set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"

PASS=0
FAIL=0
FAILED_TESTS=()
ok()   { printf '  ok   - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL - %s\n' "$1"; FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); }

assert_eq() {
  # $1=actual $2=expected $3=test_name
  if [[ "$1" == "$2" ]]; then ok "$3"; else fail "$3 (got '$1', want '$2')"; fi
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- 1. The real pins ---------------------------------------------------------
(
  # shellcheck disable=SC1091
  source "${REPO_DIR}/lib/pinned_versions.sh"
  [[ "${UV_VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    && echo "ok version" || echo "bad version"
  for platform in LINUX_X86_64 LINUX_AARCH64 MACOS_ARM64 MACOS_X86_64; do
    url_var="UV_WHEEL_${platform}_URL"
    sha_var="UV_WHEEL_${platform}_SHA256"
    url="${!url_var:-}"
    sha="${!sha_var:-}"
    if [[ "$url" == https://files.pythonhosted.org/packages/*/uv-"${UV_VERSION}"-py3-none-*.whl ]]; then
      echo "ok url ${platform}"
    else
      echo "bad url ${platform}"
    fi
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] && echo "ok sha ${platform}" || echo "bad sha ${platform}"
  done
) > "$TMP/pins.out"
while read -r verdict what platform; do
  if [[ "$verdict" == ok ]]; then
    ok "pinned_versions.sh pins uv ${what} ${platform:-}"
  else
    fail "pinned_versions.sh pins uv ${what} ${platform:-}"
  fi
done < "$TMP/pins.out"

# --- 2. Platform selection ----------------------------------------------------
(
  # shellcheck disable=SC1091
  source "${REPO_DIR}/lib/pinned_versions.sh"
  # shellcheck disable=SC1091
  source "${REPO_DIR}/lib/install_uv.sh"
  echo "Linux-x86_64 $(grq_uv_wheel_pin Linux x86_64)"
  echo "Linux-aarch64 $(grq_uv_wheel_pin Linux aarch64)"
  echo "Darwin-arm64 $(grq_uv_wheel_pin Darwin arm64)"
  echo "Darwin-x86_64 $(grq_uv_wheel_pin Darwin x86_64)"
  if grq_uv_wheel_pin FreeBSD amd64 >/dev/null 2>&1; then
    echo "FreeBSD accepted"
  else
    echo "FreeBSD refused"
  fi
  echo "want-Linux-x86_64 ${UV_WHEEL_LINUX_X86_64_URL} ${UV_WHEEL_LINUX_X86_64_SHA256}"
  echo "want-Linux-aarch64 ${UV_WHEEL_LINUX_AARCH64_URL} ${UV_WHEEL_LINUX_AARCH64_SHA256}"
  echo "want-Darwin-arm64 ${UV_WHEEL_MACOS_ARM64_URL} ${UV_WHEEL_MACOS_ARM64_SHA256}"
  echo "want-Darwin-x86_64 ${UV_WHEEL_MACOS_X86_64_URL} ${UV_WHEEL_MACOS_X86_64_SHA256}"
) > "$TMP/select.out" 2>/dev/null
for platform in Linux-x86_64 Linux-aarch64 Darwin-arm64 Darwin-x86_64; do
  got=$(grep "^${platform} " "$TMP/select.out" | cut -d' ' -f2-)
  want=$(grep "^want-${platform} " "$TMP/select.out" | cut -d' ' -f2-)
  if [[ -n "$want" && "$got" == "$want" ]]; then
    ok "grq_uv_wheel_pin picks the ${platform} wheel"
  else
    fail "grq_uv_wheel_pin picks the ${platform} wheel (got '$got')"
  fi
done
if grep -qx "FreeBSD refused" "$TMP/select.out"; then
  ok "grq_uv_wheel_pin refuses a platform with no pinned wheel"
else
  fail "grq_uv_wheel_pin refuses a platform with no pinned wheel"
fi

# --- 3. Install from a fixture wheel -----------------------------------------
FIXTURE_VERSION="9.9.9"
mkdir -p "$TMP/fixture"
cat > "$TMP/fixture/uv" <<'EOF'
#!/bin/sh
echo "uv 9.9.9 (fixture)"
EOF
printf '#!/bin/sh\necho uvx\n' > "$TMP/fixture/uvx"
WHEEL="$TMP/fixture/uv-${FIXTURE_VERSION}-py3-none-any.whl"
python3 -I - "$WHEEL" "$TMP/fixture" "$FIXTURE_VERSION" <<'EOF'
import sys, zipfile
wheel, src, version = sys.argv[1:4]
with zipfile.ZipFile(wheel, "w") as z:
    for name in ("uv", "uvx"):
        z.write(f"{src}/{name}", f"uv-{version}.data/scripts/{name}")
    z.writestr(f"uv-{version}.dist-info/WHEEL", "Wheel-Version: 1.0\n")
EOF
WHEEL_SHA=$(sha256_of "$WHEEL")

# A curl stub: records each call and copies the fixture wheel to `-o <path>`.
mkdir -p "$TMP/stubbin"
cat > "$TMP/stubbin/curl" <<EOF
#!/bin/bash
echo "\$*" >> "$TMP/curl.calls"
out=""
while (( \$# > 0 )); do
  if [[ "\$1" == "-o" ]]; then out="\$2"; shift; fi
  shift
done
cp "$WHEEL" "\$out"
EOF
chmod +x "$TMP/stubbin/curl"

run_install() {
  # run_install <home> <sha256>: install with every platform pinned to the
  # fixture wheel, so the host's own uname does not matter.
  local home="$1" sha="$2"
  (
    export HOME="$home" PATH="$TMP/stubbin:$PATH"
    # shellcheck disable=SC1091
    source "${REPO_DIR}/lib/install_uv.sh"
    UV_VERSION="$FIXTURE_VERSION"
    for platform in LINUX_X86_64 LINUX_AARCH64 MACOS_ARM64 MACOS_X86_64; do
      printf -v "UV_WHEEL_${platform}_URL" '%s' "https://files.pythonhosted.org/packages/xx/uv-${FIXTURE_VERSION}-py3-none-any.whl"
      printf -v "UV_WHEEL_${platform}_SHA256" '%s' "$sha"
    done
    grq_install_uv "$home/.local/bin"
  )
}

rm -f "$TMP/curl.calls"
if run_install "$TMP/home-ok" "$WHEEL_SHA" >/dev/null 2>&1; then
  ok "grq_install_uv succeeds on a wheel matching its pin"
else
  fail "grq_install_uv succeeds on a wheel matching its pin"
fi
if [[ -x "$TMP/home-ok/.local/bin/uv" && -x "$TMP/home-ok/.local/bin/uvx" ]]; then
  ok "grq_install_uv puts executable uv and uvx in ~/.local/bin"
else
  fail "grq_install_uv puts executable uv and uvx in ~/.local/bin"
fi
assert_eq "$("$TMP/home-ok/.local/bin/uv" --version 2>/dev/null)" "uv 9.9.9 (fixture)" \
  "the installed uv is the binary from the wheel"
if grep -q -- "--proto =https --tlsv1.2" "$TMP/curl.calls" 2>/dev/null; then
  ok "grq_install_uv downloads over strict TLS"
else
  fail "grq_install_uv downloads over strict TLS"
fi

rm -f "$TMP/curl.calls"
run_install "$TMP/home-ok" "$WHEEL_SHA" >/dev/null 2>&1
if [[ ! -s "$TMP/curl.calls" ]]; then
  ok "grq_install_uv skips the download when the pinned uv is already there"
else
  fail "grq_install_uv skips the download when the pinned uv is already there"
fi

BAD_SHA=$(printf '0%.0s' {1..64})
if run_install "$TMP/home-bad" "$BAD_SHA" >/dev/null 2>&1; then
  fail "grq_install_uv fails on a SHA-256 mismatch"
else
  ok "grq_install_uv fails on a SHA-256 mismatch"
fi
if [[ ! -e "$TMP/home-bad/.local/bin/uv" ]]; then
  ok "grq_install_uv installs nothing on a SHA-256 mismatch"
else
  fail "grq_install_uv installs nothing on a SHA-256 mismatch"
fi

# --- 4. The block each per-user ~/setup.sh embeds -----------------------------
(
  # shellcheck disable=SC1091
  source "${REPO_DIR}/lib/pinned_versions.sh"
  # shellcheck disable=SC1091
  source "${REPO_DIR}/lib/install_uv.sh"
  { echo '#!/bin/bash'; grq_uv_setup_block; } > "$TMP/block.sh"
  echo "${UV_VERSION} ${UV_WHEEL_LINUX_X86_64_SHA256} ${UV_WHEEL_MACOS_ARM64_URL}" > "$TMP/block.want"
)
if bash -n "$TMP/block.sh" 2>/dev/null; then
  ok "grq_uv_setup_block renders valid bash"
else
  fail "grq_uv_setup_block renders valid bash"
fi
read -r want_version want_sha want_url < "$TMP/block.want"
for needle in "UV_VERSION=${want_version}" "$want_sha" "$want_url" \
    'grq_install_uv "$HOME/.local/bin"'; do
  if grep -F -- "$needle" "$TMP/block.sh" >/dev/null; then
    ok "rendered block carries ${needle:0:40}"
  else
    fail "rendered block carries ${needle:0:40}"
  fi
done

# --- 5. Every per-user setup heredoc embeds the block ------------------------
for parent in \
    "${REPO_DIR}/MacOS/setup.sh" \
    "${REPO_DIR}/MacOS/add-user.sh" \
    "${REPO_DIR}/Ubuntu/setup.sh"; do
  label="$(basename "$(dirname "$parent")")/$(basename "$parent")"
  if grep -F 'lib/install_uv.sh' "$parent" >/dev/null \
      && grep -F '$(grq_uv_setup_block)' "$parent" >/dev/null; then
    ok "$label embeds the uv install block"
  else
    fail "$label embeds the uv install block"
  fi
done

# --- 6. The rendered per-user ~/setup.sh runs the block ----------------------
# Expand each parent's per-user heredoc the way provisioning does (minus sudo)
# and check the script a user actually runs is valid bash with the uv install.
render_user_setup() {
  # render_user_setup <parent>: print the expanded per-user setup.sh heredoc.
  local parent="$1" body
  body=$(awk 'prev ~ /tee "\$(SCRIPT_PATH|USER_HOME\/setup\.sh)" > \/dev\/null <<EOF$/ && /^#!\/bin\/bash$/ {on=1}
              on && /^EOF$/ {exit}
              on {print}
              {prev=$0}' "$parent")
  (
    # shellcheck disable=SC1091
    source "${REPO_DIR}/lib/pinned_versions.sh"
    # shellcheck disable=SC1091
    source "${REPO_DIR}/lib/install_uv.sh"
    # shellcheck disable=SC2034
    NODE_NUMBER=42
    eval "cat <<EOF
${body}
EOF"
  )
}
for parent in \
    "${REPO_DIR}/MacOS/setup.sh" \
    "${REPO_DIR}/MacOS/add-user.sh" \
    "${REPO_DIR}/Ubuntu/setup.sh"; do
  label="$(basename "$(dirname "$parent")")/$(basename "$parent")"
  rendered="$TMP/rendered-${label//\//-}"
  render_user_setup "$parent" > "$rendered" 2>/dev/null
  if [[ -s "$rendered" ]] && bash -n "$rendered" 2>/dev/null; then
    ok "$label renders a valid per-user setup.sh"
  else
    fail "$label renders a valid per-user setup.sh"
  fi
  if grep -F 'grq_install_uv "$HOME/.local/bin"' "$rendered" >/dev/null; then
    ok "$label's rendered setup.sh installs uv"
  else
    fail "$label's rendered setup.sh installs uv"
  fi
done

echo ""
echo "Pass: $PASS  Fail: $FAIL"
if (( FAIL > 0 )); then
  echo "Failed tests:"
  for t in "${FAILED_TESTS[@]}"; do
    echo "  - $t"
  done
  exit 1
fi
exit 0
