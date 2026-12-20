#!/bin/bash
# Install Magento

. .env
# .env.customer overrides the master .env, the environment's .env.ENV both (STACK_ENV from ~/.bashrc, see docker.sh)
[ ! -f .env.customer ] || . .env.customer
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"
. .env.secrets
ENV_OVERRIDE=".env.${STACK_ENV:-production}"
export COMPOSE_ENV_FILES=".env$([ ! -f .env.customer ] || echo ",.env.customer")$([ ! -f "${ENV_OVERRIDE}" ] || echo ",${ENV_OVERRIDE}"),.env.secrets"

MAGENX_INSTALL_GITHUB_REPO="https://raw.githubusercontent.com/magenx/Magento-2-server-installation/master"

docker compose exec -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb \
  mariadb -hmariadb -uroot -e "
    DROP DATABASE IF EXISTS test;
    DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';
    CREATE DATABASE IF NOT EXISTS ${MARIADB_DATABASE};
    CREATE USER IF NOT EXISTS '${MARIADB_USER}'@'%' IDENTIFIED BY '${MARIADB_PASSWORD}';
    ALTER USER '${MARIADB_USER}'@'%' IDENTIFIED BY '${MARIADB_PASSWORD}';
    GRANT ALL ON ${MARIADB_DATABASE}.* TO '${MARIADB_USER}'@'%';"

# Get Magento composer.json
docker compose run --rm magento composer create-project --repository-url=https://repo.magento.com/ magento/project-community-edition . --no-install

# Composer replace bloatware
sed -i '/"conflict":/ {
r php/config/cli/composer_replace
N
}' ${MAGENTO_ROOT_PATH}/${CURRENT_SYMLINK}/composer.json

# Install Magento packages
docker compose run --rm magento composer install

echo ""
read -e -p "  [?] Execute magento setup:install? [y/n][n]: " INSTALL_MAGENTO
if [ "${INSTALL_MAGENTO}" == "y" ]; then
MAGENTO_ADMIN_PASSWORD=$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9%&?' | fold -w 12 | head -n 1)
# setup:install expands each ${VAR} below inside the container, from its own environment, so the
# passwords never appear on the host command line; the admin password goes in with -e.
# TIMEZONE is in the container environment too; -e keeps the value of this shell (.env.customer and .env.ENV included).
export MAGENTO_ADMIN_PASSWORD TIMEZONE
docker compose run --rm -e MAGENTO_ADMIN_PASSWORD -e TIMEZONE --entrypoint /bin/sh magento -c 'exec php bin/magento setup:install \
 --base-url="https://${DOMAIN}/" \
 --db-host="mariadb:3306" \
 --db-name="${MARIADB_DATABASE}" \
 --db-user="${MARIADB_USER}" \
 --db-password="${MARIADB_PASSWORD}" \
 --admin-firstname="admin" \
 --admin-lastname="admin" \
 --admin-email="admin@${DOMAIN}" \
 --admin-user="admin" \
 --admin-password="${MAGENTO_ADMIN_PASSWORD}" \
 --language="en_US" \
 --currency="EUR" \
 --timezone="${TIMEZONE}" \
 --cleanup-database \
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
 --cache-backend-redis-port="6380" \
 --cache-backend-redis-db="0" \
 --cache-backend-redis-password="${VALKEY_PASSWORD}" \
 --cache-backend-redis-compress-data="1" \
 --cache-backend-redis-compression-lib="l4z" \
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
fi
