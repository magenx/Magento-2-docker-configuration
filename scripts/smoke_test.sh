#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Smoke tests of a running stack, after: docker compose up -d --wait (every service but magento and cloudflared)
# Checks php extensions, composer, nginx -t, the cloudflared binary and the private admin vhost on 127.0.0.1:8081
# (docker-compose.ci.yml): / answers 404, /rabbitmq/ the RabbitMQ UI, /mariadb/ the Adminer login page.
# Starts adminer (profile "adminer") and packistry (profile "packistry").
# Run from the repo root with COMPOSE_FILE and COMPOSE_ENV_FILES set.
# Usage: bash scripts/smoke_test.sh   (run by the release and build-test workflows)
# # ---------------------------------------------------------------------------------------------------------------------#

set -e

# shellcheck source=/dev/null
. ./.env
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
docker compose exec -T nginx nginx -t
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
# packistry (profile packistry): database, container, and its only client, the magento container, on backend
bash scripts/install_packistry.sh
# a public repository straight in the database: the packistry CLI is interactive only
docker compose exec -T -e MYSQL_PWD="$(. ./.env.secrets && echo "${MARIADB_ROOT_PASSWORD}")" mariadb \
  mariadb -uroot "${PACKISTRY_DATABASE}" -e "INSERT IGNORE INTO repositories (name, path, public, created_at, updated_at)
    VALUES ('ci', 'ci', 1, NOW(), NOW());"
# from the magento container, the registry client, with php only
body=$(docker compose run --rm --no-deps --entrypoint php magento \
  -r 'echo file_get_contents("http://packistry:8080/r/ci/packages.json");')
grep -qF 'http:\/\/packistry:8080\/r\/ci\/p2\/' <<< "${body}" \
  || { echo "::error::magento > packistry:8080/r/ci/packages.json: ${body:0:300}"; exit 1; }

docker compose ps
