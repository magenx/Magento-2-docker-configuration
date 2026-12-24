#!/bin/bash
# PHP OPcache of the running php-fpm with cachetool, over FastCGI on the php container network.
# Usage, from the deployed stack (/opt/BRAND/stack/current), as root:
#   bash scripts/opcache.sh opcache:status
#   bash scripts/opcache.sh opcache:reset
# cachetool writes a temporary php file to shared/var/tmp and php-fpm runs it from the same path,
# so both run as DHI_STACK_UID. cachetool.phar: bash scripts/install_tools.sh cachetool
# PHP_IMAGE is a dhi.io image: docker login dhi.io
set -euo pipefail
. .env
# the server's environment: STACK_ENV when set, else code_tag of the deputy config that docker.sh writes, else production
STACK_ENV="${STACK_ENV:-$(sed -n "s/^ *code_tag: '\(.*\)'\$/\1/p" /etc/magenx-deputy-go/config.yaml 2> /dev/null | head -1 || true)}"
STACK_ENV="${STACK_ENV:-production}"
# .env.customer overrides the master .env, the environment's .env.ENV both
[ ! -f .env.customer ] || . .env.customer
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"

CACHETOOL="${CACHETOOL:-/usr/local/bin/cachetool.phar}"
[ -f "${CACHETOOL}" ] || { echo "${CACHETOOL} is missing: bash scripts/install_tools.sh cachetool" >&2; exit 1; }
[ "$#" -gt 0 ] || set -- opcache:status

TMP_DIR="${MAGENTO_ROOT_PATH}/shared/var/tmp"
# host side: userns-remap maps container uid DHI_STACK_UID to host uid 1DHI_STACK_UID (deputy-stack.yaml)
mkdir -p "${TMP_DIR}"
chown "1${DHI_STACK_UID}:1${DHI_STACK_UID}" "${TMP_DIR}"

# COLUMNS and LINES: the console asks stty for the terminal size otherwise, the image has no stty
docker run --rm \
  --network container:php \
  --volumes-from php \
  --user "${DHI_STACK_UID}:${DHI_STACK_UID}" \
  -e COLUMNS=120 -e LINES=50 \
  -v "${CACHETOOL}:/cachetool.phar:ro" \
  "${PHP_IMAGE}" \
  /cachetool.phar "$@" \
  --fcgi="127.0.0.1:9000" \
  --tmp-dir="${TMP_DIR}"
