#!/bin/bash
# # ---------------------------------------------------------------------------------------------------------------------#
# CI only: what magenx-deputy-go does on a server from deputy-stack.yaml, for the test stack of the workflows.
#   - the files of the manifest from their templates, never overwritten (.env.customer, custom/)
#   - .env.secrets from its template, with a throwaway value for every key the manifest generates
# Servers never run this: deputy applies the manifest itself, with owner, mode, ACL and the dirs.
# Reads the simple YAML of deputy-stack.yaml line by line: keep its "- path:", "template:" and "- name:" lines as they are.
# Usage, from the repository: bash scripts/ci_stack_files.sh
# # ---------------------------------------------------------------------------------------------------------------------#

set -euo pipefail

cd "$(dirname "$0")/.."

manifest=deputy-stack.yaml

# "path template" of each entry of files:
awk '
  /^[a-z]/ { section = $1 }
  section == "files:" && $1 == "-" && $2 == "path:" { path = $3 }
  section == "files:" && $1 == "template:" { print path, $2 }
' "${manifest}" | tr -d "\"'" | while read -r path template; do
  if [ -d "${template}" ]; then
    # each missing file, like deputy: a later release can add one
    (cd "${template}" && find . -type f) | while read -r file; do
      [ -e "${path}/${file}" ] || install -D -m 0644 "${template}/${file}" "${path}/${file}"
    done
  elif [ ! -e "${path}" ]; then
    cp "${template}" "${path}"
  fi
done

[ -f .env.secrets ] || cp .env.secrets.template .env.secrets
awk '/^[a-z]/ { section = $1 } section == "secrets:" && $1 == "-" && $2 == "name:" { print $3 }' "${manifest}" \
  | tr -d "\"'" | while read -r name; do
  sed -i "/^${name}=/d" .env.secrets
  echo "${name}=$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9' | head -c 32)" >> .env.secrets
done
chmod 600 .env.secrets
