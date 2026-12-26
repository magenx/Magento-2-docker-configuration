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
# mariadb durability (mariadb/config/my.cnf): binary log on, every commit synced to disk
db=$(docker compose exec -T mariadb sh -c 'MYSQL_PWD="${MARIADB_ROOT_PASSWORD}" mariadb -uroot -N -B -e \
  "SELECT @@log_bin, @@sync_binlog, @@innodb_flush_log_at_trx_commit, @@binlog_format"' | tr -s '[:space:]' ' ' | sed 's/ $//')
[ "${db}" = "1 1 1 ROW" ] || { echo "::error::mariadb: log_bin sync_binlog innodb_flush_log_at_trx_commit binlog_format are '${db}', want '1 1 1 ROW'"; exit 1; }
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
