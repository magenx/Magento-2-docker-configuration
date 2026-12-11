#!/bin/bash

. .env
# the environment's .env.ENV overrides .env (STACK_ENV from ~/.bashrc, see docker.sh)
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"
. .env.secrets
ENV_OVERRIDE=".env.${STACK_ENV:-production}"
export COMPOSE_ENV_FILES=".env$([ ! -f "${ENV_OVERRIDE}" ] || echo ",${ENV_OVERRIDE}"),.env.secrets"

docker compose exec -it rabbitmq rabbitmqctl delete_user guest
docker compose exec -it rabbitmq rabbitmqctl add_vhost ${BRAND}
docker compose exec -it rabbitmq rabbitmqctl set_permissions -p ${BRAND} ${BRAND} ".*" ".*" ".*"
