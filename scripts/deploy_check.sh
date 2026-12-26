#!/bin/bash
# Interactive check of a server set up by docker.sh: deputy, the stack, the Magento release and the shop.
# Run as root on the server, any time after docker.sh: /opt/BRAND/stack/current/scripts/deploy_check.sh
# It reads the deputy config docker.sh wrote and changes nothing, except where it asks first: an immediate
# deputy check (POST /check), waiting for the first code deploy, and creating an admin user.
#
# Usage: deploy_check.sh [-y]     -y: answer yes to waiting and the deputy check, no to the admin user

set -uo pipefail

CONFIG="${DEPUTY_CONFIG:-/etc/magenx-deputy-go/config.yaml}"
BINARY="${DEPUTY_BINARY:-/usr/local/sbin/magenx-deputy-go}"
ASSUME_YES=""
[ "${1:-}" = "-y" ] && ASSUME_YES=1

GREEN="\e[32m" RED="\e[31m" YELLOW="\e[33m" RESET="\e[0m"
passed=0 failed=0
ok() { echo -e "  ${GREEN}PASS${RESET} $*"; passed=$((passed + 1)); }
bad() { echo -e "  ${RED}FAIL${RESET} $*"; failed=$((failed + 1)); }
note() { echo -e "  ${YELLOW}....${RESET} $*"; }
section() { echo; echo "== $*"; }
ask() { # ask QUESTION DEFAULT(y|n): returns 0 for yes
  local a
  if [ -n "${ASSUME_YES}" ]; then [ "$2" = "y" ]; return; fi
  read -r -p "  $1 [$([ "$2" = y ] && echo Y/n || echo y/N)] " a
  a="${a:-$2}"
  [[ "${a}" =~ ^[Yy] ]]
}
# cfg KEY: a quoted scalar of the deputy config, as docker.sh writes it ("  key: 'value'")
cfg() { sed -n "s/^ *$1: '\(.*\)'\$/\1/p" "${CONFIG}" | head -1; }
# json KEY.PATH: a field of the deputy status JSON on stdin, empty when missing
json() { python3 -c 'import json, sys
v = json.load(sys.stdin)
for k in sys.argv[1].split("."):
    v = v.get(k) if isinstance(v, dict) else None
print("" if v is None else v)' "$1" 2>/dev/null; }

[ "$(id -u)" = "0" ] || { echo "run as root" >&2; exit 1; }
[ -f "${CONFIG}" ] || { echo "${CONFIG} not found: run docker.sh first" >&2; exit 1; }
command -v python3 > /dev/null || { echo "python3 is needed for the status JSON" >&2; exit 1; }

BRAND=$(cfg default_brand) DOMAIN=$(cfg default_domain) LISTEN=$(cfg listen_addr)
CODE_TAG=$(cfg code_tag) STACK_DIR=$(cfg dir)
CURRENT="/opt/${BRAND}/magento/public/current"
STATUS_URL="http://${LISTEN}/status"
compose=("${BINARY}" compose -config "${CONFIG}" --)
echo "brand ${BRAND}, domain ${DOMAIN}, code tag ${CODE_TAG}, deputy ${LISTEN}"

section "deputy"
if systemctl is-active -q magenx-deputy-go 2> /dev/null; then ok "service magenx-deputy-go is active"; else bad "service magenx-deputy-go is not active: journalctl -u magenx-deputy-go -n 50"; fi
note "$("${BINARY}" version 2>&1)"
status=$(curl -fsS --max-time 5 "${STATUS_URL}" 2>/dev/null) || status=""
if [ -n "${status}" ]; then ok "GET ${STATUS_URL}"; else bad "GET ${STATUS_URL} does not answer"; fi
if [ -n "${status}" ] && ask "check the registry tags now (POST /check) instead of waiting for the interval?" y; then
  curl -fsS --max-time 10 -X POST "http://${LISTEN}/check" > /dev/null && note "check started" || bad "POST /check failed"
  sleep 5
  status=$(curl -fsS --max-time 5 "${STATUS_URL}" 2>/dev/null) || status=""
fi

section "stack"
stack_version=$(json stack.version <<< "${status}")
if [ -n "${stack_version}" ]; then ok "stack ${stack_version} (tag $(json stack.tag <<< "${status}"))"; else bad "no stack release deployed"; fi
err=$(json stack.error <<< "${status}")
[ -z "${err}" ] || bad "last stack error ($(json stack.failed_version <<< "${status}")): ${err}"
[ -f "${STACK_DIR}/current/docker-compose.yml" ] && ok "${STACK_DIR}/current is a stack release" || bad "${STACK_DIR}/current has no docker-compose.yml"
services=$("${compose[@]}" ps -a --format '{{.Service}} {{.State}} {{.Health}}' 2>/dev/null)
if [ -z "${services}" ]; then
  bad "docker compose ps lists no containers"
else
  while read -r name state health; do
    case "${state}/${health}" in
      running/healthy | running/) ok "${name}: ${state}${health:+, ${health}}" ;;
      exited/) note "${name}: exited (a one-shot job)" ;;
      *) bad "${name}: ${state}${health:+, ${health}}: doco logs --tail 50 ${name}" ;;
    esac
  done <<< "${services}"
fi
# backups (profile "backup"): the last dump and binary log snapshot, errors
if grep -q '^backup ' <<< "${services}"; then
  if out=$("${compose[@]}" exec -T backup backup.sh status 2>&1); then
    ok "backup: $(grep -E '^(binary log|dump):' <<< "${out}" | tr -s ' ' | paste -sd ',' | sed 's/,/, /')"
  else
    bad "backup: $(grep -vE '^(repository|lineage):' <<< "${out}" | tr -s ' ' | paste -sd ';' | sed 's/;/; /g')"
  fi
fi
grep -Eq "source: '?env\.php\.dist'?\$" "${CONFIG}" && ok "deputy links app/etc/env.php to env.php.dist" \
  || bad "the deputy config has no env.php.dist link: run docker.sh of the current stack again"

section "code"
code_version=$(json code.version <<< "${status}")
if [ -z "${code_version}" ] && [ -n "${status}" ] && ask "no Magento release yet: wait for deputy to deploy tag ${CODE_TAG} (up to 20 minutes)?" y; then
  note "waiting; deploy log: journalctl -u magenx-deputy-go -f"
  for _ in $(seq 80); do
    sleep 15
    status=$(curl -fsS --max-time 5 "${STATUS_URL}" 2>/dev/null) || continue
    code_version=$(json code.version <<< "${status}")
    err=$(json code.error <<< "${status}")
    [ -z "${code_version}" ] && [ -z "${err}" ] || break
    printf '.'
  done
  echo
fi
err=$(json code.error <<< "${status}")
[ -z "${err}" ] || bad "last code error ($(json code.failed_version <<< "${status}")): ${err}"
if [ -z "${code_version}" ]; then
  bad "no Magento release deployed (tag ${CODE_TAG})"
else
  ok "Magento release ${code_version}"
  release=$(readlink -f "${CURRENT}")
  [ -d "${release}" ] && ok "${CURRENT} -> ${release}" || bad "${CURRENT} is not a release"
  [ "$(readlink "${release}/app/etc/env.php")" = "env.php.dist" ] && ok "app/etc/env.php -> env.php.dist" \
    || bad "app/etc/env.php is not the link to env.php.dist: $(ls -l "${release}/app/etc/env.php" 2>&1)"
  magento() { "${compose[@]}" run --rm --no-deps -T -w "${release}" magento "$@" 2>&1; }
  out=$(magento setup:db:status) && ok "setup:db:status: $(tail -1 <<< "${out}")" || bad "setup:db:status: $(tail -1 <<< "${out}")"
  out=$(magento app:config:status) && ok "app:config:status: $(tail -1 <<< "${out}")" || bad "app:config:status: $(tail -1 <<< "${out}")"
  out=$(magento store:list)
  grep -q "| default " <<< "${out}" && ok "store view default exists" || bad "store:list has no store view default: ${out}"
  out=$(magento deploy:mode:show) && note "$(tail -1 <<< "${out}")"
fi

section "shop https://${DOMAIN}"
page=$(mktemp)
code=$(curl -s -o "${page}" -w '%{http_code}' --max-time 20 "https://${DOMAIN}/")
if grep -qi "configuration file has changed" "${page}"; then
  bad "/ answers \"The configuration file has changed\": app:config:import"
elif [[ "${code}" =~ ^(200|301|302|404)$ ]]; then
  ok "/ answers ${code}"
else
  bad "/ answers ${code:-nothing}"
fi
rm -f "${page}"
out=$(curl -s --max-time 20 "https://${DOMAIN}/graphql" -H 'Content-Type: application/json' \
  -d '{"query":"{storeConfig{store_code base_url}}"}')
store=$(json data.storeConfig.store_code <<< "${out}")
[ -n "${store}" ] && ok "GraphQL storeConfig: store ${store}, $(json data.storeConfig.base_url <<< "${out}")" \
  || bad "GraphQL storeConfig: ${out:0:200}"

if [ -n "${code_version}" ] && [ -z "${ASSUME_YES}" ] && ask "create a Magento admin user now (it asks for the values)?" n; then
  section "admin user"
  # with a terminal: admin:user:create asks for each value, the password stays off the command line
  "${compose[@]}" run --rm --no-deps -w "$(readlink -f "${CURRENT}")" magento admin:user:create \
    && ok "admin user created; the admin path is ADMIN_PATH in $(cfg shared_dir)/.env.secrets" || bad "admin:user:create failed"
fi

echo
echo -e "passed ${GREEN}${passed}${RESET}, failed $([ "${failed}" = 0 ] && echo -e "${GREEN}0${RESET}" || echo -e "${RED}${failed}${RESET}")"
[ "${failed}" = 0 ]
