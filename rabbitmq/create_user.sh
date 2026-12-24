#!/bin/bash

. .env
# the server's environment: STACK_ENV when set, else code_tag of the deputy config that docker.sh writes, else production
STACK_ENV="${STACK_ENV:-$(sed -n "s/^ *code_tag: '\(.*\)'\$/\1/p" /etc/magenx-deputy-go/config.yaml 2> /dev/null | head -1 || true)}"
STACK_ENV="${STACK_ENV:-production}"
# .env.customer overrides the master .env, the environment's .env.ENV both
[ ! -f .env.customer ] || . .env.customer
[ ! -f ".env.${STACK_ENV:-production}" ] || . ".env.${STACK_ENV:-production}"
. .env.secrets
ENV_OVERRIDE=".env.${STACK_ENV:-production}"
export COMPOSE_ENV_FILES=".env$([ ! -f .env.customer ] || echo ",.env.customer")$([ ! -f "${ENV_OVERRIDE}" ] || echo ",${ENV_OVERRIDE}"),.env.secrets"

docker compose exec -it rabbitmq rabbitmqctl delete_user guest
docker compose exec -it rabbitmq rabbitmqctl add_vhost ${BRAND}
docker compose exec -it rabbitmq rabbitmqctl set_permissions -p ${BRAND} ${BRAND} ".*" ".*" ".*"
