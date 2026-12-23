#!/bin/bash
# The Magento database step of a code deploy. magenx-deputy-go runs it before the switch (pre_switch_commands, leader
# only) while the old release still serves. COMPOSE is docker compose of the deployed stack, set by the deputy
# config that docker.sh writes: "magenx-deputy-go compose -config FILE --". The release ships app/etc/env.php.dist: the
# stack's php/config/cli/env.php, which reads the connections and keys from the container environment. Deputy links
# app/etc/env.php to it (shared_links).
#   - the database has tables: setup:upgrade when setup:db:status reports changes, else app:config:import when
#     app:config:status reports changes
#   - the database is empty and MAGENTO_INSTALL=1 (docker.sh --install): setup:install, without an admin user
#   - the database is empty otherwise: the deploy stops, import the database first
# setup:install never gets --cleanup-database: it would drop the tables of a database that is not empty.
#
# Usage: magento_db.sh RELEASE_DIR

set -euo pipefail

die() { echo "magento_db.sh: $*" >&2; exit 1; }
release_dir="${1:?usage: magento_db.sh RELEASE_DIR}"
env_php="${release_dir}/app/etc/env.php"
[ -f "${env_php}" ] || die "${env_php} is missing: commit php/config/cli/env.php of the stack as" \
  "app/etc/env.php.dist in the shop repository (deputy links app/etc/env.php to it)"

read -r -a compose <<< "${COMPOSE:-magenx-deputy-go compose --}"
# bin/magento of the new release in the magento CLI container; the other services are already running
magento() { "${compose[@]}" run --rm --no-deps -T -w "${release_dir}" magento "$@"; }

# app/etc/config.php of the release can carry scopes, themes and system values (app:config:dump; a build without
# a database needs the scopes and themes). Magento serves no request until a change is imported ("The configuration
# file has changed"), and neither setup:db:status nor setup:install looks at it. app:config:status exits 2 when an
# import is needed
config_import() {
  local rc=0
  magento app:config:status > /dev/null 2>&1 || rc=$?
  case "${rc}" in
    0) echo "magento_db.sh: app/etc/config.php is imported" ;;
    2) echo "magento_db.sh: app:config:import"; magento app:config:import --no-interaction ;;
    *) die "app:config:status failed (exit ${rc})" ;;
  esac
}

# the DHI mariadb image creates only root (MARIADB_DATABASE, MARIADB_USER and MARIADB_PASSWORD are not read):
# the shop's database and user come from here, as root inside the mariadb container, with the password of
# .env.secrets. Also drops the anonymous users and the test database of mariadb-install-db. Runs on every
# deploy and changes nothing when all is in place; no password on a command line
"${compose[@]}" exec -T mariadb sh -s <<'EOS' || die "cannot create the database and user of the shop"
set -eu
for v in "${MARIADB_USER}" "${MARIADB_DATABASE}"; do
  case "${v}" in
    "" | *[!A-Za-z0-9_-]*) echo "MARIADB_USER and MARIADB_DATABASE: set, letters, digits, _ and - only" >&2; exit 1 ;;
  esac
done
case "${MARIADB_PASSWORD}" in
  "" | *"'"* | *\\*) echo "MARIADB_PASSWORD must be set, without ' or \\" >&2; exit 1 ;;
esac
MYSQL_PWD="${MARIADB_ROOT_PASSWORD}" exec mariadb -uroot <<SQL
DELETE FROM mysql.global_priv WHERE User = '';
DROP DATABASE IF EXISTS test;
CREATE DATABASE IF NOT EXISTS \`${MARIADB_DATABASE}\`;
CREATE USER IF NOT EXISTS '${MARIADB_USER}'@'%' IDENTIFIED BY '${MARIADB_PASSWORD}';
ALTER USER '${MARIADB_USER}'@'%' IDENTIFIED BY '${MARIADB_PASSWORD}';
GRANT ALL ON \`${MARIADB_DATABASE}\`.* TO '${MARIADB_USER}'@'%';
FLUSH PRIVILEGES;
SQL
EOS

# counted as the shop's own database user, inside the mariadb container: no password on a command line
tables=$("${compose[@]}" exec -T mariadb sh -c 'MYSQL_PWD="${MARIADB_PASSWORD}" exec mariadb -u"${MARIADB_USER}" -N -B \
  -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE()" "${MARIADB_DATABASE}"')
[[ "${tables}" =~ ^[0-9]+$ ]] || die "cannot count the tables of the database: ${tables}"

if [ "${tables}" != "0" ]; then
  if magento setup:db:status > /dev/null 2>&1; then
    echo "magento_db.sh: database is up to date"
    config_import
  else
    # setup:upgrade also imports app/etc/config.php
    echo "magento_db.sh: setup:upgrade"
    magento setup:upgrade --keep-generated
  fi
  exit 0
fi
[ "${MAGENTO_INSTALL:-0}" = "1" ] || die "the database is empty: import the shop's database, or run docker.sh" \
  "with --install for a new shop"

# setup:install writes the values it gets into app/etc/env.php: it gets a copy of its own, not the link to
# env.php.dist, and the environment version comes back afterwards, also when it fails
if [ -L "${env_php}" ]; then
  link=$(readlink "${env_php}")
  owner=$(stat -c '%u:%g' "${release_dir}")
  cp -p --remove-destination "${env_php}" "${env_php}.install"
  mv -f "${env_php}.install" "${env_php}"
  trap 'ln -sfn "${link}" "${env_php}" && chown -h "${owner}" "${env_php}"' EXIT
else
  cp -p "${env_php}" "${env_php}.deputy"
  trap 'mv -f "${env_php}.deputy" "${env_php}"' EXIT
fi
echo "magento_db.sh: empty database, setup:install"
# each ${VAR} is expanded by the shell in the container, from its environment: the secrets stay off the host
# command line and out of the deputy log
"${compose[@]}" run --rm --no-deps -T -w "${release_dir}" --entrypoint /bin/sh magento -c 'exec php bin/magento setup:install \
 --base-url="https://${DOMAIN}/" \
 --backend-frontname="${ADMIN_PATH}" \
 --key="${CRYPT_KEY}" \
 --db-host="mariadb:3306" \
 --db-name="${MARIADB_DATABASE}" \
 --db-user="${MARIADB_USER}" \
 --db-password="${MARIADB_PASSWORD}" \
 --language="en_US" \
 --currency="EUR" \
 --timezone="${TIMEZONE}" \
 --use-rewrites="1" \
 --session-save="redis" \
 --session-save-redis-host="session" \
 --session-save-redis-port="6379" \
 --session-save-redis-log-level="3" \
 --session-save-redis-db="0" \
 --session-save-redis-password="${VALKEY_PASSWORD}" \
 --session-save-redis-compression-lib="lz4" \
 --cache-backend="redis" \
 --cache-backend-redis-server="cache" \
 --cache-backend-redis-port="6379" \
 --cache-backend-redis-db="0" \
 --cache-backend-redis-password="${VALKEY_PASSWORD}" \
 --cache-backend-redis-compress-data="1" \
 --cache-backend-redis-compression-lib="lz4" \
 --amqp-host="rabbitmq" \
 --amqp-port="5672" \
 --amqp-user="${BRAND}" \
 --amqp-password="${RABBITMQ_PASSWORD}" \
 --amqp-virtualhost="${BRAND}" \
 --consumers-wait-for-messages="0" \
 --search-engine="opensearch" \
 --opensearch-host="opensearch" \
 --opensearch-port="9200" \
 --opensearch-index-prefix="${BRAND}" \
 --opensearch-enable-auth="0"'
config_import
echo "magento_db.sh: installed without an admin user: create one with doco run --rm magento admin:user:create"
