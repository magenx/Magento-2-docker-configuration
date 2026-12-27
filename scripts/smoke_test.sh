#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Smoke tests of a running stack, after: docker compose up -d --wait (every service but magento and cloudflared)
# Checks php extensions, composer, nginx -t, the cloudflared binary and the private admin vhost on 127.0.0.1:8081
# (docker-compose.ci.yml): / answers 404, /rabbitmq/ the RabbitMQ UI, /mariadb/ the Adminer login page.
# Starts adminer (profile "adminer"). Run from the repo root with COMPOSE_FILE and COMPOSE_ENV_FILES set.
# Usage: bash scripts/smoke_test.sh   (run by the release and build-test workflows)
# # ---------------------------------------------------------------------------------------------------------------------#

set -e

# shellcheck source=/dev/null
. ./.env
# shellcheck source=/dev/null
[ ! -f .env.customer ] || . ./.env.customer
tmp="${RUNNER_TEMP:-$(mktemp -d)}"

# the php service runs the fpm runtime image, it has php-fpm and no php cli
for svc_bin in php:php-fpm magento:php; do
  svc="${svc_bin%%:*}"
  modules=$(docker compose run --rm --no-deps --entrypoint "${svc_bin#*:}" "${svc}" -m)
  for ext in ${PHP_EXTENSION} redis igbinary lz4; do
    grep -qix "${ext}" <<< "${modules}" || { echo "::error::${svc}: php extension ${ext} not loaded"; exit 1; }
  done
done
docker compose run --rm --no-deps --entrypoint php magento /usr/local/bin/composer --version
# per customer settings read at start, not built in (README "Platform images"):
# TIMEZONE in php.ini, custom/php.ini loaded through conf.d/zzz-runtime.ini (bind mount)
tz=$(docker compose run --rm --no-deps --entrypoint php magento -r 'echo date_default_timezone_get();')
[ "${tz}" = "${TIMEZONE}" ] || { echo "::error::magento: php timezone ${tz}, want TIMEZONE ${TIMEZONE}"; exit 1; }
docker compose run --rm --no-deps --entrypoint php magento --ini | grep -q 'zzz-runtime.ini' \
  || { echo "::error::magento: conf.d/zzz-runtime.ini (custom/php.ini) not loaded"; exit 1; }
# varnish: secret (VARNISH_SECRET, varnish-runtime volume) and custom.vcl (custom/varnish.vcl, bind mount)
docker compose exec -T varnish varnishadm vcl.list
docker compose exec -T nginx nginx -t
# mariadb (mariadb/config/my.cnf): 12.3, binary log on, every commit synced to disk, snapshot isolation off
db=$(docker compose exec -T mariadb sh -c 'MYSQL_PWD="${MARIADB_ROOT_PASSWORD}" mariadb -uroot -N -B -e \
  "SELECT LEFT(VERSION(), 5), @@log_bin, @@sync_binlog, @@innodb_flush_log_at_trx_commit, @@binlog_format, @@innodb_snapshot_isolation"' | tr -s '[:space:]' ' ' | sed 's/ $//')
[ "${db}" = "12.3. 1 1 1 ROW 0" ] || { echo "::error::mariadb: version log_bin sync_binlog innodb_flush_log_at_trx_commit binlog_format innodb_snapshot_isolation are '${db}', want '12.3. 1 1 1 ROW 0'"; exit 1; }
# backups (profile "backup", backup/backup.sh), local repository in the backup volume: a dump, a binary log snapshot,
# a restore to a point in time between two inserts, a restore to the end of the binary log, then a new dump
export BACKUP_REPOSITORY=/var/cache/backup/ci-repo BACKUP_PASSWORD=ci-backup
backup() { docker compose run --rm --no-deps -T backup "$@"; }
dbq() { docker compose exec -T mariadb sh -c 'MYSQL_PWD="${MARIADB_ROOT_PASSWORD}" mariadb -uroot -N -B "${MARIADB_DATABASE}" -e "$1"' sh "$1"; }
# the DHI mariadb image creates only root, scripts/magento_db.sh creates the database on a server
docker compose exec -T mariadb sh -c 'MYSQL_PWD="${MARIADB_ROOT_PASSWORD}" mariadb -uroot -e "CREATE DATABASE IF NOT EXISTS \`${MARIADB_DATABASE}\`"'
dbq "CREATE TABLE ci_backup (id INT PRIMARY KEY); INSERT INTO ci_backup VALUES (1)"
backup once
dbq "INSERT INTO ci_backup VALUES (2)"
sleep 2
point=$(docker compose run --rm --no-deps -T --entrypoint date backup '+%F %T')
sleep 2
dbq "INSERT INTO ci_backup VALUES (3)"
backup binlog
backup restore --time "${point}" --yes
rows=$(dbq 'SELECT GROUP_CONCAT(id ORDER BY id) FROM ci_backup')
[ "${rows}" = "1,2" ] || { echo "::error::backup: restore to ${point} has rows ${rows}, want 1,2"; exit 1; }
backup restore --yes
rows=$(dbq 'SELECT GROUP_CONCAT(id ORDER BY id) FROM ci_backup')
[ "${rows}" = "1,2,3" ] || { echo "::error::backup: restore to the end has rows ${rows}, want 1,2,3"; exit 1; }
backup once
backup status
dbq "DROP TABLE ci_backup"
# cloudflared is not started: no tunnel token in CI. Its binary must run with the service hardening.
docker compose run --rm --no-deps cloudflared version
# private admin vhost (nginx:8081, the tunnel target): RabbitMQ and Adminer (adminer profile)
docker compose up -d --no-build --wait --wait-timeout 120 adminer
code=$(curl -s -o "${tmp}/rabbitmq.html" -w '%{http_code}' http://127.0.0.1:8081/rabbitmq/)
[ "${code}" = 200 ] || {
  # the body tells nginx (html error page) from rabbitmq (json, path_prefix not applied) apart
  echo "::error::nginx:8081/rabbitmq/ answered ${code}: $(head -c 300 "${tmp}/rabbitmq.html")"
  docker compose exec -T rabbitmq rabbitmqctl eval 'application:get_env(rabbitmq_management, path_prefix).' || true
  exit 1
}
# adminer started after nginx: the "resolve" upstream picks it up on the next DNS refresh
# (resolver valid=30s, http.d/core.conf), so nginx answers 502 "no live upstreams" until then
for _ in $(seq 1 12); do
  code=$(curl -s -o "${tmp}/adminer.html" -w '%{http_code}' http://127.0.0.1:8081/mariadb/)
  [ "${code}" = 200 ] && grep -q 'Adminer' "${tmp}/adminer.html" && break
  sleep 5
done
[ "${code}" = 200 ] && grep -q 'Adminer' "${tmp}/adminer.html" \
  || { echo "::error::nginx:8081/mariadb/ is not the Adminer login page (${code}): $(head -c 300 "${tmp}/adminer.html")"; exit 1; }
# / never redirects to the admin path: it answers 404
code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8081/)
[ "${code}" = 404 ] || { echo "::error::nginx:8081/ answered ${code}, want 404 (no redirect to ADMIN_PATH)"; exit 1; }
docker compose ps
