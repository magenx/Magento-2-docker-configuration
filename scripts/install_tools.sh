#!/bin/bash
# Install the supply chain tools used by the release and image-scan workflows and on the server:
#   cosign - signs images and verifies signatures and SBOM attestations
#   syft   - generates the SBOM (SPDX) of an image
#   trivy  - scans images for known CVEs
#   cachetool - PHP OPcache status and reset over FastCGI (scripts/opcache.sh), a phar for any arch, not in the default set
#   crane  - pushes the stack bundle to an OCI registry for magenx-deputy-go (release workflow), not in the default set
#   deputy - magenx-deputy-go (docker.sh), installed as magenx-deputy-go, not in the default set
# Versions and sha256 sums are pinned here, update them together.
# The sums are read by name ("${!sha}"), shellcheck cannot see that. deputy is pinned by version only, see below.
# shellcheck disable=SC2034
# Usage: bash scripts/install_tools.sh [cosign] [syft] [trivy] [cachetool] [crane] [deputy]   (default: cosign syft trivy)
# Target directory: INSTALL_DIR (default /usr/local/bin), needs write access to it.
set -euo pipefail

COSIGN_VERSION=3.1.4
COSIGN_SHA256_amd64=424e2c97d0b45fd7a6b608a87f090f35633f4c23ece5f092d48bba11aaf4bbfa
COSIGN_SHA256_arm64=ade83b7aac62e131cacfe96d958948b2150cc9efec46a570a2649b8e27dedad2

SYFT_VERSION=1.55.0
SYFT_SHA256_amd64=bb65249542db5fedeeb4d3f9b018b75e7264dbfbbb10486f044581a92f90490d
SYFT_SHA256_arm64=929bd163db2d7cd2255d3bcb8967208079813d7b46b0c952f7b794d8e2c7d304

TRIVY_VERSION=0.76.1
TRIVY_SHA256_amd64=c7cbe3137fb8a48a17574bede3dd6beb16742d1e9772929940fc90082c39d9c0
TRIVY_SHA256_arm64=e174dff2a6dba5e3ae41f8d0537a6324405bd08132497340304c6b20e0f16a1f

CACHETOOL_VERSION=12.0.0
CACHETOOL_SHA256=4bd3df7435a47cf1034d0d6385f4d32e1da18e08acbe3894fb10e511414dba9d

CRANE_VERSION=0.22.1
CRANE_SHA256_amd64=0ab7a1d6932a213aed964ce97666c3077fe691c8606413674a8b3e0b9ec4cda0
CRANE_SHA256_arm64=898c0cff975f898a33e8c4580bdafb0e7c02c7faa33374e946762f97c4ab7110

# the first published release with the stack manifest (deputy-stack.yaml) and compose. Version only, no sha256: magenx-deputy-go releases
# are immutable (repository setting), the assets of a published release cannot change; the install checks that
# the binary reports this version. DEPUTY_VERSION in the environment overrides it.
DEPUTY_VERSION="${DEPUTY_VERSION:-3.1.3}"

INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"

case "$(uname -m)" in
  x86_64|amd64) arch=amd64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

# download url to file, fail unless its sha256 matches
fetch() {
  local url="$1" file="$2" sha256="$3"
  curl -fsSL --retry 3 -o "${file}" "${url}"
  echo "${sha256}  ${file}" | sha256sum -c --quiet - \
    || { echo "sha256 mismatch: ${url}" >&2; exit 1; }
}

install_cosign() {
  local sha="COSIGN_SHA256_${arch}"
  fetch "https://github.com/sigstore/cosign/releases/download/v${COSIGN_VERSION}/cosign-linux-${arch}" \
    "${tmp}/cosign" "${!sha}"
  install -m 0755 "${tmp}/cosign" "${INSTALL_DIR}/cosign"
}

install_syft() {
  local sha="SYFT_SHA256_${arch}"
  fetch "https://github.com/anchore/syft/releases/download/v${SYFT_VERSION}/syft_${SYFT_VERSION}_linux_${arch}.tar.gz" \
    "${tmp}/syft.tar.gz" "${!sha}"
  tar -xzf "${tmp}/syft.tar.gz" -C "${tmp}" syft
  install -m 0755 "${tmp}/syft" "${INSTALL_DIR}/syft"
}

install_trivy() {
  local sha="TRIVY_SHA256_${arch}" asset=64bit
  [ "${arch}" = arm64 ] && asset=ARM64
  fetch "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-${asset}.tar.gz" \
    "${tmp}/trivy.tar.gz" "${!sha}"
  tar -xzf "${tmp}/trivy.tar.gz" -C "${tmp}" trivy
  install -m 0755 "${tmp}/trivy" "${INSTALL_DIR}/trivy"
}

# runs inside a php container (scripts/opcache.sh mounts it), so not executable here
install_cachetool() {
  fetch "https://github.com/gordalina/cachetool/releases/download/${CACHETOOL_VERSION}/cachetool.phar" \
    "${tmp}/cachetool.phar" "${CACHETOOL_SHA256}"
  install -m 0644 "${tmp}/cachetool.phar" "${INSTALL_DIR}/cachetool.phar"
}

install_crane() {
  local sha="CRANE_SHA256_${arch}" name
  # release archives are named after uname -m
  case "${arch}" in amd64) name=x86_64 ;; *) name="${arch}" ;; esac
  fetch "https://github.com/google/go-containerregistry/releases/download/v${CRANE_VERSION}/go-containerregistry_Linux_${name}.tar.gz" \
    "${tmp}/crane.tar.gz" "${!sha}"
  tar -xzf "${tmp}/crane.tar.gz" -C "${tmp}" crane
  install -m 0755 "${tmp}/crane" "${INSTALL_DIR}/crane"
}

install_deputy() {
  local url="https://github.com/magenxcommerce/magenx-deputy-go/releases/download/v${DEPUTY_VERSION}/magenx-deputy-go-linux-${arch}"
  curl -fsSL --retry 3 -o "${tmp}/magenx-deputy-go" "${url}"
  chmod 0755 "${tmp}/magenx-deputy-go"
  "${tmp}/magenx-deputy-go" version | grep -qxF "magenx-deputy-go v${DEPUTY_VERSION}" \
    || { echo "deputy: ${url} does not report version ${DEPUTY_VERSION}" >&2; exit 1; }
  install -m 0755 "${tmp}/magenx-deputy-go" "${INSTALL_DIR}/magenx-deputy-go"
}

[ "$#" -gt 0 ] || set -- cosign syft trivy
for tool in "$@"; do
  case "${tool}" in
    cosign|syft|trivy|cachetool|crane|deputy) "install_${tool}"; echo "installed ${tool} in ${INSTALL_DIR}" ;;
    *) echo "unknown tool: ${tool}" >&2; exit 1 ;;
  esac
done
