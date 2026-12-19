#!/usr/bin/env bash
# Installs the pinned actionlint binary with SHA-256 verification and caching.
#
# Replaces `bash <(curl .../download-actionlint.bash)` which:
# - piped curl without --fail/--retry directly into tar (so transient HTTP
#   429/5xx error pages broke with "gzip: stdin: not in gzip format"),
# - lagged one release behind because upstream bumps the script default after
#   tagging the release (e.g. v1.7.12 script downloaded v1.7.11),
# - executed an unverified remote script and wrote ./actionlint into the
#   repository workspace.
#
# Stdout emits strictly the installed binary path so callers can capture it
# with `actionlint_bin=$(bash .github/scripts/install-actionlint.sh)`. All log
# messages and checksum verification output are routed to stderr.
#
# Usage: bash .github/scripts/install-actionlint.sh [DEST_DIR]

set -euo pipefail

ACTIONLINT_VERSION="1.7.12"
ACTIONLINT_SHA256_LINUX_AMD64="8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8"
ACTIONLINT_SHA256_LINUX_ARM64="325e971b6ba9bfa504672e29be93c24981eeb1c07576d730e9f7c8805afff0c6"
ACTIONLINT_SHA256_DARWIN_AMD64="5b44c3bc2255115c9b69e30efc0fecdf498fdb63c5d58e17084fd5f16324c644"
ACTIONLINT_SHA256_DARWIN_ARM64="aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f"

dest_dir="${1:-${ACTIONLINT_CACHE_DIR:-${HOME}/.cache/actionlint}}"
bin_path="${dest_dir}/actionlint"

installed_version() {
  "$1" -version 2>/dev/null | head -n 1 | tr -d '\r'
}

verify_sha256() {
  local expected="$1"
  local file="$2"
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s  %s\n' "$expected" "$file" | sha256sum -c - >&2
  elif command -v shasum >/dev/null 2>&1; then
    printf '%s  %s\n' "$expected" "$file" | shasum -a 256 -c - >&2
  else
    echo "Neither sha256sum nor shasum is available to verify actionlint" >&2
    return 1
  fi
}

if [ -x "$bin_path" ] && [ "$(installed_version "$bin_path")" = "$ACTIONLINT_VERSION" ]; then
  echo "Using cached actionlint ${ACTIONLINT_VERSION} at ${bin_path}" >&2
  printf '%s\n' "$bin_path"
  exit 0
fi

case "$(uname -s)" in
  Linux) os="linux" ;;
  Darwin) os="darwin" ;;
  *)
    echo "Unsupported OS for install-actionlint.sh: $(uname -s)" >&2
    exit 1
    ;;
esac

case "$(uname -m)" in
  x86_64 | amd64) arch="amd64" ;;
  aarch64 | arm64) arch="arm64" ;;
  *)
    echo "Unsupported architecture for install-actionlint.sh: $(uname -m)" >&2
    exit 1
    ;;
esac

case "${os}_${arch}" in
  linux_amd64) expected_sha256="$ACTIONLINT_SHA256_LINUX_AMD64" ;;
  linux_arm64) expected_sha256="$ACTIONLINT_SHA256_LINUX_ARM64" ;;
  darwin_amd64) expected_sha256="$ACTIONLINT_SHA256_DARWIN_AMD64" ;;
  darwin_arm64) expected_sha256="$ACTIONLINT_SHA256_DARWIN_ARM64" ;;
  *)
    echo "No pinned SHA-256 for ${os}/${arch}" >&2
    exit 1
    ;;
esac

asset="actionlint_${ACTIONLINT_VERSION}_${os}_${arch}.tar.gz"
url="https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/${asset}"

tmp_dir="$(mktemp -d)"
cleanup() {
  rm -rf "${tmp_dir:-}"
}
trap cleanup EXIT

archive_path="${tmp_dir}/${asset}"
downloaded=false

if command -v gh >/dev/null 2>&1 && [ -n "${GH_TOKEN:-}" ]; then
  delay=2
  for attempt in 1 2 3 4; do
    echo "Downloading ${asset} via gh (attempt ${attempt}/4)" >&2
    if gh release download "v${ACTIONLINT_VERSION}" \
      --repo rhysd/actionlint \
      --pattern "$asset" \
      --dir "$tmp_dir" \
      --clobber >&2; then
      downloaded=true
      break
    fi
    if [ "$attempt" -lt 4 ]; then
      echo "gh release download failed; retrying in ${delay}s" >&2
      sleep "$delay"
      delay=$((delay * 2))
    fi
  done
fi

if [ "$downloaded" != "true" ]; then
  echo "Downloading ${url} via curl" >&2
  curl -fsSL \
    --retry 5 \
    --retry-delay 2 \
    --retry-all-errors \
    --connect-timeout 15 \
    --max-time 60 \
    -o "$archive_path" \
    "$url"
fi

verify_sha256 "$expected_sha256" "$archive_path"

extract_dir="${tmp_dir}/extract"
mkdir -p "$extract_dir"
tar -xzf "$archive_path" -C "$extract_dir" actionlint
chmod +x "${extract_dir}/actionlint"

actual_version="$(installed_version "${extract_dir}/actionlint")"
if [ "$actual_version" != "$ACTIONLINT_VERSION" ]; then
  echo "Expected actionlint ${ACTIONLINT_VERSION}, got '${actual_version}'" >&2
  exit 1
fi

mkdir -p "$dest_dir"
mv -f "${extract_dir}/actionlint" "${bin_path}.tmp.$$"
mv -f "${bin_path}.tmp.$$" "$bin_path"

echo "Installed actionlint ${ACTIONLINT_VERSION} to ${bin_path}" >&2
printf '%s\n' "$bin_path"
