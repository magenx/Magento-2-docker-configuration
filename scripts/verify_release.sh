#!/bin/bash
# Check that every image of a release is signed by this repo's release workflow before it is pulled.
# Usage: bash scripts/verify_release.sh [--sbom] <docker-compose.release.yml | file with "<service> <image@digest>" lines>
#   --sbom  also check the signed SPDX SBOM attestation of each image
# The public key is cosign/cosign.pub next to this script, COSIGN_PUBLIC_KEY overrides it.
# Registry credentials come from docker login (a read-only token of the image registry).
# Signatures have no transparency log entry (cosign/signing-config.json), hence --insecure-ignore-tlog:
# trust comes from the key alone, keep the private key in the repo secrets only.
# Exit code 0 when all images verify, 1 otherwise. Images that fail are listed.
set -euo pipefail

sbom=false
if [ "${1:-}" = "--sbom" ]; then
  sbom=true
  shift
fi
file="${1:?usage: verify_release.sh [--sbom] <docker-compose.release.yml>}"
key="${COSIGN_PUBLIC_KEY:-$(dirname "$0")/../cosign/cosign.pub}"

command -v cosign > /dev/null || { echo "cosign is not installed: bash scripts/install_tools.sh cosign" >&2; exit 1; }
[ -f "${key}" ] || { echo "public key not found: ${key}" >&2; exit 1; }

# lock file: "  <service>:" followed by "    image: <ref>@sha256:..."; otherwise two columns
if grep -q '^services:' "${file}"; then
  images=$(awk '/^  [A-Za-z0-9_.-]+:$/ {svc = $1; sub(/:$/, "", svc)} /^    image: / {print svc, $2}' "${file}")
else
  images=$(cat "${file}")
fi
[ -n "${images}" ] || { echo "no images in ${file}" >&2; exit 1; }

verify=(--key "${key}" --insecure-ignore-tlog=true)
failed=()
while read -r svc image; do
  [ -n "${svc}" ] || continue
  if [[ "${image}" != *@sha256:* ]]; then
    echo "${svc}: FAILED, not pinned by digest: ${image}"
    failed+=("${svc}")
    continue
  fi
  if ! cosign verify "${verify[@]}" "${image}" > /dev/null 2>&1 < /dev/null; then
    echo "${svc}: FAILED, no valid signature"
    failed+=("${svc}")
    continue
  fi
  if ${sbom} && ! cosign verify-attestation "${verify[@]}" --type spdxjson "${image}" > /dev/null 2>&1 < /dev/null; then
    echo "${svc}: FAILED, no valid SBOM attestation"
    failed+=("${svc}")
    continue
  fi
  echo "${svc}: OK"
done <<< "${images}"

if [ "${#failed[@]}" -gt 0 ]; then
  echo "verification failed: ${failed[*]}" >&2
  exit 1
fi
