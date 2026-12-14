#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Install Packistry, the private Composer registry (profile packistry), see README.
# Adds PACKISTRY_APP_KEY and PACKISTRY_DB_PASSWORD to .env.secrets when missing (servers bootstrapped before
# Packistry), creates its MariaDB database and user, starts the container and runs its migrations.
# Run as root from /opt/BRAND/docker, with mariadb running and PACKISTRY_DOMAIN set in .env.
# Safe to run again: it keeps existing secrets, the database and its data.
# # ---------------------------------------------------------------------------------------------------------------------#

set -e

. .env
# the environment's .env.ENV overrides .env (STACK_ENV from ~/.bashrc, see docker.sh)
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"
ENV_OVERRIDE=".env.${STACK_ENV:-production}"
export COMPOSE_ENV_FILES=".env$([ ! -f "${ENV_OVERRIDE}" ] || echo ",${ENV_OVERRIDE}"),.env.secrets"

[ -n "${PACKISTRY_DOMAIN}" ] || { echo "  [!] set PACKISTRY_DOMAIN in .env first, e.g. repo.${DOMAIN}"; exit 1; }

# secrets of servers bootstrapped before Packistry: appended once, never replaced
if ! grep -q '^PACKISTRY_DB_PASSWORD=' .env.secrets; then
  echo "PACKISTRY_DB_PASSWORD='$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9%&?' | fold -w 32 | head -n 1)'" >> .env.secrets
fi
if ! grep -q '^PACKISTRY_APP_KEY=' .env.secrets; then
  echo "PACKISTRY_APP_KEY='base64:$(head -c 32 /dev/urandom | base64)'" >> .env.secrets
fi
chmod 600 .env.secrets
. .env.secrets

docker compose exec -T -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb \
  mariadb -hmariadb -uroot -e "
    CREATE DATABASE IF NOT EXISTS \`${PACKISTRY_DATABASE}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
    CREATE USER IF NOT EXISTS '${PACKISTRY_DATABASE}'@'%' IDENTIFIED BY '${PACKISTRY_DB_PASSWORD}';
    ALTER USER '${PACKISTRY_DATABASE}'@'%' IDENTIFIED BY '${PACKISTRY_DB_PASSWORD}';
    GRANT ALL ON \`${PACKISTRY_DATABASE}\`.* TO '${PACKISTRY_DATABASE}'@'%';"

# --no-deps: mariadb is running, never recreate it here (a release lock file may pin another image)
docker compose --profile packistry up -d --no-build --no-deps --wait packistry
# its start script migrates too, but that fails when the container started before the database existed
docker compose exec -T packistry php artisan migrate --force --no-interaction

cat <<MSG

  Packistry is running. Public on https://${PACKISTRY_DOMAIN}/r/<repository>/ once:
    - the load balancer sends ${PACKISTRY_DOMAIN} to varnish, like ${DOMAIN}
    - varnish and nginx run a release with the packistry server block and know PACKISTRY_DOMAIN
      (doco up -d varnish nginx-runtime nginx, with -f docker-compose.release.yml on release servers)
  Add "packistry" to COMPOSE_PROFILES in .env so that doco up starts it. Then, interactive:
    doco exec packistry packistry add:user
    doco exec packistry packistry add:repository
    doco exec packistry packistry add:source
    doco exec packistry packistry add:package
    doco exec packistry packistry add:deploy-token
MSG
