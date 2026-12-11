#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Fails when an environment override (.env.ENV, e.g. .env.staging) sets a value that is built into an image.
# Images are built once from .env and run in every environment: such a value would be ignored on that
# environment's servers, or differ between the image and the containers. Built in = an ARG of a Dockerfile.
# Usage: bash scripts/check_env_overrides.sh   (run by the release workflow)
# # ---------------------------------------------------------------------------------------------------------------------#

set -euo pipefail

cd "$(dirname "$0")/.."

build_keys=$(grep -ohP '^\s*ARG\s+\K[A-Za-z0-9_]+' -- */Dockerfile | sort -u)

status=0
for file in .env.*; do
  name="${file#.env.}"
  # .env.ENV only: not .env.secrets, .env.template
  [[ "${name}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || continue
  case "${name}" in secrets|template) continue ;; esac
  keys=$(grep -oE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' "${file}" \
    | sed -E 's/^[[:space:]]*(export[[:space:]]+)?//; s/=$//' | sort -u)
  built=$(comm -12 <(printf '%s\n' "${keys}") <(printf '%s\n' "${build_keys}") | tr '\n' ' ')
  if [ -n "${built}" ]; then
    echo "${file}: built into images, cannot differ per environment: ${built}" >&2
    status=1
  else
    echo "${file}: ok"
  fi
done
exit "${status}"
