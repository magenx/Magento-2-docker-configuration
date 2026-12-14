#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Install Packistry, the private Composer registry (profile packistry), see README.
# Adds PACKISTRY_APP_KEY and PACKISTRY_DB_PASSWORD to .env.secrets when missing (servers bootstrapped before
# Packistry), creates its MariaDB database and user, starts the container and runs its migrations.
# Run as root from /opt/BRAND/docker, with mariadb running.
# Safe to run again: it keeps existing secrets, the database and its data.
# # ---------------------------------------------------------------------------------------------------------------------#

set -e

. .env
# the environment's .env.ENV overrides .env (STACK_ENV from ~/.bashrc, see docker.sh)
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"
ENV_OVERRIDE=".env.${STACK_ENV:-production}"
export COMPOSE_ENV_FILES=".env$([ ! -f "${ENV_OVERRIDE}" ] || echo ",${ENV_OVERRIDE}"),.env.secrets"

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
# packages.description is varchar(255): longer composer.json descriptions fail the import on MariaDB
# (SQLSTATE[22001] 1406 Data too long for column 'description'). Widen it, a no-op once it is TEXT.
docker compose exec -T -e MYSQL_PWD="$PACKISTRY_DB_PASSWORD" mariadb \
  mariadb -hmariadb -u"${PACKISTRY_DATABASE}" "${PACKISTRY_DATABASE}" -e "
    ALTER TABLE packages MODIFY description TEXT NULL;"

cat <<'MSG'

  Packistry runs on http://packistry:8080 (backend network, magento container only).
  Add "packistry" to COMPOSE_PROFILES in .env so that doco up starts it. Then, interactive:
    doco exec packistry packistry add:user
    doco exec packistry packistry add:repository
    doco exec packistry packistry add:source
    doco exec packistry packistry add:package
    doco exec packistry packistry add:deploy-token
  Composer setup of the magento container: see README, Private Composer registry.
MSG
