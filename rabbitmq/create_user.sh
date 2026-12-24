#!/bin/bash

. .env
# .env.customer overrides the master .env, the environment's .env.ENV both (STACK_ENV from /etc/environment, see docker.sh)
[ ! -f .env.customer ] || . .env.customer
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"
. .env.secrets
ENV_OVERRIDE=".env.${STACK_ENV:-production}"
export COMPOSE_ENV_FILES=".env$([ ! -f .env.customer ] || echo ",.env.customer")$([ ! -f "${ENV_OVERRIDE}" ] || echo ",${ENV_OVERRIDE}"),.env.secrets"

docker compose exec -it rabbitmq rabbitmqctl delete_user guest
docker compose exec -it rabbitmq rabbitmqctl add_vhost ${BRAND}
docker compose exec -it rabbitmq rabbitmqctl set_permissions -p ${BRAND} ${BRAND} ".*" ".*" ".*"
