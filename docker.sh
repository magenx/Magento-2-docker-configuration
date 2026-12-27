#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Server bootstrap: docker with userns-remap, then magenx-deputy-go, which deploys the stack bundle and the Magento
# releases from the OCI registry and keeps them up to date (watch). Nothing is cloned: the stack comes from the
# signed bundle, and its deputy-stack.yaml creates the server files, secrets and Magento folders.
# Safe to run again: it keeps an existing daemon.json, secrets and customer files and rewrites the deputy config.
#
# Usage, as root:
#   REGISTRY_PASSWORD=<token> bash docker.sh BRAND --domain DOMAIN \
#     --stack-repository ghcr.io/<provider>/<brand>-stack --code-repository ghcr.io/<owner>/<shop>-release \
#     --registry-user <registry user> [options]
#
#   BRAND                   the platform name of the stack's master .env (BRAND), e.g. magento: /opt/BRAND
#   --domain DOMAIN         shop domain: written to .env.customer when the server has none
#   --stack-repository REF  the stack bundle (DEPUTY_OCI_REPOSITORY of the release workflow)
#   --code-repository REF   the Magento releases of this shop
#   --registry-user USER    registry user of REGISTRY_PASSWORD, a read-only token of the platform: the stack bundle
#                           and images (ghcr.io: a classic PAT with read:packages; Docker Hub: an access token)
#   --code-registry-user USER
#                           registry user of CODE_REGISTRY_PASSWORD, a read-only token of the shop's code, when the
#                           code is on another registry or has its own token (default: the platform login)
#   --env ENV               the server's environment (default production): code tag ENV, loads the committed .env.ENV
#   --stack-tag TAG         the stack tag to follow (default production)
#   --customer DIR          copy .env.customer and custom/ of the customer's repository checkout to the server
#   --leader                this server runs the database step and cache:flush of code deploys (one per environment)
#   --install               new shop: the first code deploy runs setup:install on the empty database
#                           (scripts/magento_db.sh). Without it an empty database stops the deploy, for an import
#   --listen ADDR           deputy POST /check and GET /status (default 127.0.0.1:8082)
#   --profiles LIST         compose profiles deputy starts, comma separated, e.g. backup or adminer,backup; "none"
#                           for none. Without it a run keeps the profiles of the current deputy config
#   --source URL            raw base URL of the stack repository: scripts/install_tools.sh and cosign/cosign.pub
#                           (default https://raw.githubusercontent.com/magenx/Magento-2-docker-configuration/main)
#   --cosign-key FILE       the release workflow's public key, instead of cosign/cosign.pub from --source
#   --non-interactive       or MAGENX_NONINTERACTIVE=1: accepts the terms, keeps old config files on apt upgrade
# Optional environment: TUNNEL_TOKEN (Cloudflare Tunnel, written to .env.secrets when it has none; without one
# cloudflared is not deployed), DEPUTY_VERSION (overrides the pin in scripts/install_tools.sh).
# Registries: any OCI registry; Docker Hub repositories are docker.io/<namespace>/<repository>.
# # ---------------------------------------------------------------------------------------------------------------------#

set -euo pipefail

YELLOW="\e[33;40m"
RESET="\e[0m"
say() { echo -e "  ${YELLOW}$*${RESET}"; }
die() { echo "docker.sh: $*" >&2; exit 1; }

[ "${EUID}" -eq 0 ] || die "run as root"

BRAND="" DOMAIN="" STACK_REPOSITORY="" CODE_REPOSITORY="" REGISTRY_USER="" CODE_REGISTRY_USER="" CUSTOMER_DIR=""
COSIGN_KEY="" PROFILES="" PROFILES_GIVEN=""
STACK_ENV="${STACK_ENV:-production}" STACK_TAG="production" IS_LEADER="false" INSTALL=0 LISTEN="127.0.0.1:8082"
SOURCE="https://raw.githubusercontent.com/magenx/Magento-2-docker-configuration/main"
NONINTERACTIVE="${MAGENX_NONINTERACTIVE:-}"
need_value() { [ "$#" -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) need_value "$@"; DOMAIN="$2"; shift ;;
    --stack-repository) need_value "$@"; STACK_REPOSITORY="$2"; shift ;;
    --code-repository) need_value "$@"; CODE_REPOSITORY="$2"; shift ;;
    --registry-user) need_value "$@"; REGISTRY_USER="$2"; shift ;;
    --code-registry-user) need_value "$@"; CODE_REGISTRY_USER="$2"; shift ;;
    --env) need_value "$@"; STACK_ENV="$2"; shift ;;
    --stack-tag) need_value "$@"; STACK_TAG="$2"; shift ;;
    --customer) need_value "$@"; CUSTOMER_DIR="$2"; shift ;;
    --listen) need_value "$@"; LISTEN="$2"; shift ;;
    --profiles) need_value "$@"; PROFILES="$2"; PROFILES_GIVEN=1; shift ;;
    --source) need_value "$@"; SOURCE="${2%/}"; shift ;;
    --cosign-key) need_value "$@"; COSIGN_KEY="$2"; shift ;;
    --leader) IS_LEADER="true" ;;
    --install) INSTALL=1 ;;
    --non-interactive) NONINTERACTIVE=1 ;;
    -*) die "unknown option $1" ;;
    *) [ -z "${BRAND}" ] || die "one BRAND only"; BRAND="$1" ;;
  esac
  shift
done

[[ "${BRAND}" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "BRAND must match [a-z0-9][a-z0-9_-]*, see the usage at the top of docker.sh"
[[ "${STACK_ENV}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "invalid environment '${STACK_ENV}'"
[[ "${STACK_TAG}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "invalid stack tag '${STACK_TAG}'"
[[ "${DOMAIN}" =~ ^[A-Za-z0-9.-]+$ ]] || die "--domain is required, e.g. --domain shop.example.com"
for ref in "${STACK_REPOSITORY}" "${CODE_REPOSITORY}"; do
  [[ "${ref}" =~ ^[a-z0-9.-]+(:[0-9]+)?/[a-z0-9._/-]+$ ]] || die "--stack-repository and --code-repository are required, e.g. ghcr.io/acme/magento-stack"
  # the registry host is the part before the first /: docker.io/acme/magento-stack, not acme/magento-stack
  host="${ref%%/*}"
  [[ "${host}" == *.* || "${host}" == *:* || "${host}" == localhost ]] \
    || die "${ref}: start with the registry host, e.g. docker.io/${ref} or ghcr.io/${ref}"
done
[[ "${REGISTRY_USER}" =~ ^[A-Za-z0-9_.-]+$ ]] || die "--registry-user is required"
[ -z "${CODE_REGISTRY_USER}" ] || [[ "${CODE_REGISTRY_USER}" =~ ^[A-Za-z0-9_.-]+$ ]] || die "invalid --code-registry-user"
[ -z "${CUSTOMER_DIR}" ] || [ -d "${CUSTOMER_DIR}" ] || die "--customer ${CUSTOMER_DIR} is not a directory"
[ -z "${COSIGN_KEY}" ] || [ -f "${COSIGN_KEY}" ] || die "--cosign-key ${COSIGN_KEY} not found"

if [ -z "${REGISTRY_PASSWORD:-}" ]; then
  [ -z "${NONINTERACTIVE}" ] || die "set REGISTRY_PASSWORD, a read-only token of the platform registry"
  read -r -s -p "  Registry token of ${REGISTRY_USER} for ${STACK_REPOSITORY%%/*} (read-only): " REGISTRY_PASSWORD
  echo
fi
[[ "${REGISTRY_PASSWORD}" =~ ^[A-Za-z0-9_.-]+$ ]] || die "REGISTRY_PASSWORD must be a token ([A-Za-z0-9_.-])"
# the shop's code: its own login with --code-registry-user, else the platform one
if [ -n "${CODE_REGISTRY_USER}" ]; then
  if [ -z "${CODE_REGISTRY_PASSWORD:-}" ]; then
    [ -z "${NONINTERACTIVE}" ] || die "set CODE_REGISTRY_PASSWORD, a read-only token of ${CODE_REPOSITORY}"
    read -r -s -p "  Registry token of ${CODE_REGISTRY_USER} for ${CODE_REPOSITORY} (read-only): " CODE_REGISTRY_PASSWORD
    echo
  fi
  [[ "${CODE_REGISTRY_PASSWORD}" =~ ^[A-Za-z0-9_.-]+$ ]] || die "CODE_REGISTRY_PASSWORD must be a token ([A-Za-z0-9_.-])"
else
  CODE_REGISTRY_USER="${REGISTRY_USER}" CODE_REGISTRY_PASSWORD="${REGISTRY_PASSWORD}"
fi

# the layout of the stack's .env: DOCKER_CONFIG_ROOT=/opt/${BRAND}, MAGENTO_ROOT_PATH=${DOCKER_CONFIG_ROOT}/magento
ROOT="/opt/${BRAND}"
MAGENTO_ROOT_PATH="${ROOT}/magento"
CURRENT_SYMLINK="public/current"
STACK_DIR="${ROOT}/stack"
SHARED_DIR="${STACK_DIR}/shared"
SITE_UID=165532 # the container user 65532 (DHI_STACK_UID) under userns-remap
CONF_DIR=/etc/magenx-deputy-go
CONFIG="${CONF_DIR}/config.yaml"
ENV_FILE="${CONF_DIR}/env"
BINARY=/usr/local/sbin/magenx-deputy-go
UNIT=/etc/systemd/system/magenx-deputy-go.service
# stack services whose image the watch never changes without confirmation (a major upgrade rewrites their data)
CONFIRM_SERVICES="mariadb,opensearch"

echo
say "BY INSTALLING ANY SOFTWARE AND BY USING ANY CONFIGURATIONS PROVIDED BY THIS SCRIPT YOU ACKNOWLEDGE AND AGREE:"
say "ALL SOFTWARE AND ALL CONFIGURATIONS PROVIDED AS IS, UNSUPPORTED AND WE ARE NOT RESPONSIBLE FOR ANY DAMAGE."
say "CONFIGURING YOUR OWN SERVER MEANS YOU ARE RESPONSIBLE FOR PERMISSIONS, UPGRADES, PATCHES AND SECURITY MONITORING."
say "THIS SCRIPT IS JUST A TEMPLATE AND COULD CONTAIN MISTAKES."
echo
if [ -n "${NONINTERACTIVE}" ]; then
  echo "--non-interactive: terms accepted"
else
  read -r -p "  [?] Do you agree to these terms? [y/n][n]: " terms_agree
  [ "${terms_agree}" = "y" ] || die "terms not accepted"
fi

echo "docker: userns-remap"
mkdir -p /etc/docker
RESTART_DOCKER=""
if [ ! -s /etc/docker/daemon.json ]; then
  echo '{ "userns-remap": "default" }' > /etc/docker/daemon.json
  # a docker installed before this run starts without userns-remap until it restarts
  RESTART_DOCKER=1
elif ! grep -q '"userns-remap"' /etc/docker/daemon.json; then
  die "/etc/docker/daemon.json exists without \"userns-remap\": add \"userns-remap\": \"default\" to it, then run docker.sh again"
fi

echo "docker: install"
export DEBIAN_FRONTEND=noninteractive
install -m 0755 -d /etc/apt/keyrings
. /etc/os-release
curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable" \
  > /etc/apt/sources.list.d/docker.list
APT_OPTIONS=()
# no conffile questions without a terminal: keep the local version
[ -z "${NONINTERACTIVE}" ] || APT_OPTIONS=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
apt-get update
apt-get "${APT_OPTIONS[@]}" upgrade -y
# acl: deputy sets the ACLs of deputy-stack.yaml; syslog-ng: the containers log to syslog
apt-get "${APT_OPTIONS[@]}" -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
  syslog-ng-core acl curl ca-certificates vim screen
systemctl enable --now docker
[ -z "${RESTART_DOCKER}" ] || systemctl restart docker

cat > /etc/sysctl.d/99-docker-maxkeys.conf <<EOF
# Session key quota fixes for Docker
kernel.keys.root_maxkeys=2000000
kernel.keys.root_maxbytes=20000000
kernel.keys.maxkeys=2000000
kernel.keys.maxbytes=20000000
EOF
sysctl -p /etc/sysctl.d/99-docker-maxkeys.conf

echo "tools: cosign (deputy checks the signatures with it), cachetool (scripts/opcache.sh), magenx-deputy-go"
tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT
curl -fsSL --retry 3 -o "${tmp}/install_tools.sh" "${SOURCE}/scripts/install_tools.sh"
bash "${tmp}/install_tools.sh" cosign cachetool
INSTALL_DIR="$(dirname "${BINARY}")" bash "${tmp}/install_tools.sh" deputy
install -d -m 0750 "${CONF_DIR}"
if [ -n "${COSIGN_KEY}" ]; then
  install -m 0644 "${COSIGN_KEY}" "${CONF_DIR}/cosign.pub"
else
  curl -fsSL --retry 3 -o "${tmp}/cosign.pub" "${SOURCE}/cosign/cosign.pub"
  install -m 0644 "${tmp}/cosign.pub" "${CONF_DIR}/cosign.pub"
fi
grep -q 'BEGIN PUBLIC KEY' "${CONF_DIR}/cosign.pub" || die "${CONF_DIR}/cosign.pub is not a cosign public key"

echo "server files in ${SHARED_DIR}: deputy-stack.yaml creates what is missing, these come first"
install -d -m 0750 "${ROOT}" "${STACK_DIR}" "${SHARED_DIR}"
# the code owner extracts and runs the releases under ${ROOT}/magento: group traverse, nothing else of ${ROOT}
chgrp "${SITE_UID}" "${ROOT}"
if [ -n "${CUSTOMER_DIR}" ]; then
  [ ! -f "${CUSTOMER_DIR}/.env.customer" ] || install -m 0640 "${CUSTOMER_DIR}/.env.customer" "${SHARED_DIR}/.env.customer"
  [ ! -d "${CUSTOMER_DIR}/custom" ] || cp -a "${CUSTOMER_DIR}/custom/." "${SHARED_DIR}/custom/"
fi
[ -f "${SHARED_DIR}/.env.customer" ] || printf 'DOMAIN="%s"\n' "${DOMAIN}" > "${SHARED_DIR}/.env.customer"
if [ -n "${TUNNEL_TOKEN:-}" ] && ! grep -qE '^TUNNEL_TOKEN=.+' "${SHARED_DIR}/.env.secrets" 2>/dev/null; then
  [[ "${TUNNEL_TOKEN}" =~ ^[A-Za-z0-9_=.-]+$ ]] || die "TUNNEL_TOKEN must be a token"
  touch "${SHARED_DIR}/.env.secrets"
  chmod 600 "${SHARED_DIR}/.env.secrets"
  sed -i '/^TUNNEL_TOKEN=/d' "${SHARED_DIR}/.env.secrets"
  echo "TUNNEL_TOKEN=${TUNNEL_TOKEN}" >> "${SHARED_DIR}/.env.secrets"
fi
EXCLUDE="[magento]"
if ! grep -qE '^TUNNEL_TOKEN=["'\'']?[A-Za-z0-9]' "${SHARED_DIR}/.env.secrets" 2>/dev/null; then
  EXCLUDE="[magento, cloudflared]"
  say "no TUNNEL_TOKEN: cloudflared is not deployed. Set it in ${SHARED_DIR}/.env.secrets, then run docker.sh again"
fi

# php, nginx and cron start in ${CURRENT_SYMLINK}: until deputy deploys the first Magento release it is an empty
# release with the shared var folder, as before the first deploy of any shop
if [ ! -e "${MAGENTO_ROOT_PATH}/${CURRENT_SYMLINK}" ]; then
  install -d -m 2750 -o "${SITE_UID}" -g "${SITE_UID}" "${MAGENTO_ROOT_PATH}" "${MAGENTO_ROOT_PATH}/releases" \
    "${MAGENTO_ROOT_PATH}/releases/placeholder" "${MAGENTO_ROOT_PATH}/public"
  install -d -m 2770 -o "${SITE_UID}" -g "${SITE_UID}" "${MAGENTO_ROOT_PATH}/shared" "${MAGENTO_ROOT_PATH}/shared/var" \
    "${MAGENTO_ROOT_PATH}/shared/var/log" "${MAGENTO_ROOT_PATH}/shared/var/tmp"
  ln -sfn "${MAGENTO_ROOT_PATH}/shared/var" "${MAGENTO_ROOT_PATH}/releases/placeholder/var"
  ln -sfn ../releases/placeholder "${MAGENTO_ROOT_PATH}/${CURRENT_SYMLINK}"
  chown -h "${SITE_UID}:${SITE_UID}" "${MAGENTO_ROOT_PATH}/releases/placeholder/var" "${MAGENTO_ROOT_PATH}/${CURRENT_SYMLINK}"
fi

# a single-quoted YAML scalar
q() { printf "'%s'" "${1//\'/\'\'}"; }

ENV_FILES="'.env', '.env.customer'"
[ "${STACK_ENV}" = "production" ] || ENV_FILES="${ENV_FILES}, '.env.${STACK_ENV}'"
ENV_FILES="${ENV_FILES}, '.env.secrets'"
# docker compose of the deployed stack, with its lock file and env files (deputy compose)
COMPOSE="${BINARY} compose -config ${CONFIG} --"
# bin/magento of the new release in the magento CLI container
MAGENTO="${COMPOSE} run --rm --no-deps -T -w {release_dir} magento"

echo "deputy: ${CONFIG}"
# the compose profiles: --profiles, else those of the config this run replaces
if [ -z "${PROFILES_GIVEN}" ]; then
  PROFILES=$(sed -n 's/^  profiles: \[\(.*\)\]$/\1/p' "${CONFIG}" 2> /dev/null | tr -d " '\"" | head -1)
fi
[ "${PROFILES}" != "none" ] || PROFILES=""
[[ "${PROFILES}" =~ ^([a-z0-9_-]+(,[a-z0-9_-]+)*)?$ ]] || die "--profiles: comma separated profile names"
[ -z "${PROFILES}" ] || say "compose profiles: ${PROFILES}"
cfg=$(mktemp "${CONF_DIR}/.config.XXXXXX")
chmod 600 "${cfg}"
cat > "${cfg}" <<EOF
# written by docker.sh: run it again to change, edits here are replaced
listen_addr: $(q "${LISTEN}")
# the release pipelines deploy by moving the tags; deputy checks them every interval, at start and on POST /check
watch:
  interval_seconds: 300
  stack_tag: $(q "${STACK_TAG}")
  code_tag: $(q "${STACK_ENV}")
  settle_seconds: 0
  check_path: /check
  status_path: /status

# the shop's code (deploy.oci_repository); the stack bundle and images use the stack registry login below
oci:
  username: $(q "${CODE_REGISTRY_USER}")
  password_env: CODE_REGISTRY_PASSWORD

deploy:
  root_dir: /opt
  default_brand: $(q "${BRAND}")
  default_domain: $(q "${DOMAIN}")
  releases_dir_name: magento/releases
  current_link_suffix: $(q "magento/${CURRENT_SYMLINK}")
  oci_repository: $(q "${CODE_REPOSITORY}")
  cosign_public_key: ${CONF_DIR}/cosign.pub
  # the container user owns the release files; bin/magento runs in the magento container: docker, so root
  run_as: '${SITE_UID}:${SITE_UID}'
  commands_run_as: root
  allow_root_commands: true
  leader_env_var: IS_LEADER
  leader_default: false
  # leader only: the database before the switch while the old release serves (setup:upgrade, or setup:install
  # on the empty database of a new shop), the caches after it
  pre_switch_commands:
    - $(q "COMPOSE='${COMPOSE}' MAGENTO_INSTALL=${INSTALL} bash ${STACK_DIR}/current/scripts/magento_db.sh {release_dir}")
  leader_commands:
    - $(q "${MAGENTO} cache:flush")
  rollback_commands:
    - $(q "${MAGENTO} cache:flush")

health_check:
  enabled: false

# persistent data of every Magento release, created by deputy-stack.yaml (dirs), and app/etc/env.php on every server:
# the release ships app/etc/env.php.dist (the stack's php/config/cli/env.php, which reads the connections and keys
# from the container environment), so the shop's build never runs bin/magento with the stack's services
shared_links:
  - source: $(q "${MAGENTO_ROOT_PATH}/shared/var")
    target: var
  - source: $(q "${MAGENTO_ROOT_PATH}/shared/pub/media")
    target: pub/media
  - source: env.php.dist
    target: app/etc/env.php

stack:
  enabled: true
  oci_repository: $(q "${STACK_REPOSITORY}")
  dir: $(q "${STACK_DIR}")
  shared_dir: $(q "${SHARED_DIR}")
  # deputy-stack.yaml may create folders below this only
  manifest_roots: [$(q "${ROOT}")]
  project_name: $(q "${BRAND}")
  env_files: [${ENV_FILES}]
  cosign_public_key: ${CONF_DIR}/cosign.pub
  registry: $(q "${STACK_REPOSITORY%%/*}")
  registry_username: $(q "${REGISTRY_USER}")
  registry_password_env: REGISTRY_PASSWORD
  exclude_services: ${EXCLUDE}
  profiles: [${PROFILES//,/, }]
  confirm_services: [${CONFIRM_SERVICES//,/, }]
  # .env.customer and .env.${STACK_ENV} cannot set a value built into the images
  pre_up_commands: ["bash scripts/check_env_overrides.sh"]
EOF
mv -f "${cfg}" "${CONFIG}"
envf=$(mktemp "${CONF_DIR}/.env.XXXXXX")
chmod 600 "${envf}"
printf 'REGISTRY_PASSWORD=%s\nCODE_REGISTRY_PASSWORD=%s\nIS_LEADER=%s\n' "${REGISTRY_PASSWORD}" "${CODE_REGISTRY_PASSWORD}" \
  "${IS_LEADER}" > "${envf}"
mv -f "${envf}" "${ENV_FILE}"

cat > "${UNIT}" <<EOF
# written by docker.sh, from magenx-deputy-go.service of magenx-deputy-go
[Unit]
Description=Magenx Deputy (Magento and stack releases from the OCI registry)
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=simple
ExecStart=${BINARY} -config ${CONFIG}
Restart=always
RestartSec=2
User=root
Group=root
CapabilityBoundingSet=CAP_CHOWN CAP_DAC_OVERRIDE CAP_FOWNER CAP_SETUID CAP_SETGID CAP_KILL
AmbientCapabilities=
EnvironmentFile=-${ENV_FILE}
StandardOutput=journal
StandardError=journal
NoNewPrivileges=true
PrivateTmp=true
ProtectControlGroups=true
ProtectKernelTunables=true
ProtectKernelModules=true
LockPersonality=true
RestrictRealtime=true
RestrictSUIDSGID=true
RemoveIPC=true
SystemCallArchitectures=native
ProtectSystem=strict
# releases, the stack and its server files; docker login and cosign of root
ReadWritePaths=${ROOT} -/root/.docker -/root/.sigstore

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload

echo "command: doco, docker compose of the deployed stack from any folder"
# a command, not a shell alias: it works in every shell, in scripts, cron and sudo, with no profile to load.
# magenx-deputy-go compose finds the stack folder, its compose files, lock file and env files itself
cat > "${BINARY%/*}/doco" <<EOF
#!/bin/sh
# written by docker.sh: docker compose of the deployed stack, e.g. doco ps, doco run --rm magento cache:flush
exec ${BINARY} compose -config ${CONFIG} -- "\$@"
EOF
chmod 0755 "${BINARY%/*}/doco"
# earlier docker.sh versions wrote an alias and exports to ~/.bashrc, and a ~/.bash_profile that only loads it,
# which hides root's ~/.profile from login shells: remove them
HOME="${HOME:-$(getent passwd root | cut -d: -f6)}"
sed -i '/^alias doco=/d; /^export STACK_ENV=/d; /^export COMPOSE_ENV_FILES=/d; /^export COMPOSE_FILE=/d' ~/.bashrc 2>/dev/null || true
[ "$(cat ~/.bash_profile 2>/dev/null)" != '[ -f ~/.bashrc ] && . ~/.bashrc' ] || rm -f ~/.bash_profile
# STACK_ENV is not exported: scripts/opcache.sh, opensearch/os and rabbitmq/create_user.sh read watch.code_tag of
# the deputy config

echo "deputy: deploy the stack (tag ${STACK_TAG}), then start the service"
set -a
. "${ENV_FILE}"
set +a
# the stack only: the service deploys the code, which may need a database import first. The first stack deploy
# confirms the images of confirm_services: there is no data yet that an image change could rewrite
BOOTSTRAP=(-config "${CONFIG}" -stack-tag "${STACK_TAG}" -skip-code)
[ -e "${STACK_DIR}/current" ] || BOOTSTRAP+=(-confirm "${CONFIRM_SERVICES}")
"${BINARY}" bootstrap "${BOOTSTRAP[@]}"
systemctl enable magenx-deputy-go

echo
say "Stack deployed to ${STACK_DIR}/current."
if [ "${INSTALL}" = "1" ] || [ -e "${MAGENTO_ROOT_PATH}/${CURRENT_SYMLINK}/app/etc/env.php" ] || systemctl is-active -q magenx-deputy-go; then
  systemctl restart magenx-deputy-go
  say "deputy deploys the Magento release of tag ${STACK_ENV}$([ "${INSTALL}" = "0" ] || echo ", setup:install on the empty database")"
else
  say "Existing shop: import the database, set its CRYPT_KEY in ${SHARED_DIR}/.env.secrets and copy pub/media"
  say "  to ${MAGENTO_ROOT_PATH}/shared/pub/media, then: systemctl start magenx-deputy-go"
  say "New shop: run docker.sh again with --install"
fi
say "status: curl -s http://${LISTEN}/status, logs: journalctl -u magenx-deputy-go -f"
