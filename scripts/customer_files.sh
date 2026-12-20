#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Creates the customer files that are missing, from their templates, and never overwrites one:
#   .env.customer       customer settings, loaded after the master .env
#   custom/php.ini      customer php settings, mounted read-only into php, magento and cron
#   custom/varnish.vcl  customer VCL, mounted read-only into varnish
# Sets an ACL on custom/ so the container user can read the files: with userns-remap, container UID
# DHI_STACK_UID is host UID 1${DHI_STACK_UID}. Default ACL entries keep that for files added or replaced later.
# Usage, from the stack directory: bash scripts/customer_files.sh   (run by docker.sh and the workflows)
# # ---------------------------------------------------------------------------------------------------------------------#

set -euo pipefail

cd "$(dirname "$0")/.."

# shellcheck source=/dev/null
. ./.env

[ -f .env.customer ] || cp .env.customer.template .env.customer

mkdir -p custom
for file in php.ini varnish.vcl; do
  [ -f "custom/${file}" ] || cp "custom.template/${file}" "custom/${file}"
done

if command -v setfacl >/dev/null 2>&1; then
  setfacl -R -m "u:1${DHI_STACK_UID}:rX,d:u:1${DHI_STACK_UID}:rX" custom
else
  echo "setfacl not found: custom/ must be readable by host UID 1${DHI_STACK_UID} (userns-remap) or by others" >&2
fi
