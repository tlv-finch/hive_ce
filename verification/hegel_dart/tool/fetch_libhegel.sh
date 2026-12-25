#!/usr/bin/env bash
# Downloads the pinned libhegel release asset for this machine into native/
# and verifies it against the sha256 published with the release (and, for
# the platforms listed below, against a checksum pinned in this script).
#
# Usage: tool/fetch_libhegel.sh            # host platform
#        tool/fetch_libhegel.sh linux-amd64 # a specific platform
#
# Needs the GitHub CLI (`gh`), authenticated.
set -euo pipefail

VERSION="0.53.7"
REPO="hegeldev/hegel"
TAG="libhegel/${VERSION}"

# Checksums pinned when this frontend was written, so a re-published asset
# is caught even if its .sha256 companion was replaced with it.
pinned_sha256() {
  case "$1" in
    libhegel-darwin-arm64.dylib) echo "2f9fb57b0978d35dc50f9c92068d1107d8ed87d0da06be2154590a3ad0083821" ;;
    hegel.h) echo "4ddd44a5dea2b1770e35869b75af0dd5faa5341eb6f6fd06fa71141234f1118e" ;;
    *) echo "" ;;
  esac
}

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dest="${here}/native"

platform="${1:-}"
if [[ -z "${platform}" ]]; then
  os="$(uname -s)"
  arch="$(uname -m)"
  case "${os}" in
    Darwin) os=darwin ;;
    Linux) os=linux ;;
    *) echo "unsupported OS: ${os}" >&2; exit 1 ;;
  esac
  case "${arch}" in
    arm64 | aarch64) arch=arm64 ;;
    x86_64 | amd64) arch=amd64 ;;
    *) echo "unsupported architecture: ${arch}" >&2; exit 1 ;;
  esac
  platform="${os}-${arch}"
fi

case "${platform}" in
  darwin-*) ext=dylib ;;
  linux-*) ext=so ;;
  windows-*) ext=dll ;;
  *) echo "unknown platform: ${platform}" >&2; exit 1 ;;
esac

asset="libhegel-${platform}.${ext}"

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

for name in "${asset}" hegel.h; do
  gh release download "${TAG}" -R "${REPO}" -p "${name}" -p "${name}.sha256" -D "${tmp}" --clobber
  published="$(awk '{print $1}' "${tmp}/${name}.sha256")"
  actual="$(shasum -a 256 "${tmp}/${name}" | awk '{print $1}')"
  if [[ "${published}" != "${actual}" ]]; then
    echo "sha256 mismatch for ${name}: published ${published}, got ${actual}" >&2
    exit 1
  fi
  pinned="$(pinned_sha256 "${name}")"
  if [[ -n "${pinned}" && "${pinned}" != "${actual}" ]]; then
    echo "sha256 of ${name} (${actual}) differs from the pinned ${pinned}" >&2
    exit 1
  fi
  echo "verified ${name} ${actual}"
done

mkdir -p "${dest}"
cp "${tmp}/${asset}" "${dest}/${asset}"
cp "${tmp}/hegel.h" "${dest}/hegel.h"
echo "installed ${dest}/${asset}"
