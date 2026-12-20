#!/bin/bash

# Minimal Docker bootstrap script
# User Namespace Remap Setup
# Uses the 'default' setting for automatic setup
# Install docker and pulls docker compose config

set -e

YELLOW="\e[33;40m"
RESET="\e[0m"

YELLOWTXT () {
        MESSAGE=${@:-"${RESET}Error: No message passed"}
        echo -e "  ${YELLOW}${MESSAGE}${RESET}"
}

_echo () {
  echo -en "  $@"
}
_space() {
    local count=${1:-1}
    printf '%0.s\n' $(seq 1 $count)
}

# Check root
if [ "$EUID" -ne 0 ]; then
    echo "Please run as root"
    exit 1
fi

# Usage: docker.sh BRAND [--env ENV] [--non-interactive]
# --env ENV (or STACK_ENV, default production): the environment of this server. Loads the committed .env.ENV
#   after .env (e.g. .env.staging), see README, Environments
# --non-interactive (or MAGENX_NONINTERACTIVE=1), for cloud-init and other unattended installs:
#   accepts the terms, opens no editor and keeps old config files on apt upgrade. Any failure stops the install.
BRAND=""
NONINTERACTIVE="${MAGENX_NONINTERACTIVE:-}"
STACK_ENV="${STACK_ENV:-production}"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --non-interactive) NONINTERACTIVE=1 ;;
    --env)
      if [ "$#" -lt 2 ]; then
        echo "--env needs an environment, e.g. --env staging"
        exit 1
      fi
      STACK_ENV="$2"
      shift ;;
    --env=*) STACK_ENV="${1#--env=}" ;;
    -*) echo "Unknown option: $1"; exit 1 ;;
    *) BRAND="$1" ;;
  esac
  shift
done
if [ -z "${BRAND}" ]; then
  echo "Usage: docker.sh BRAND [--env ENV] [--non-interactive]"
  exit 1
fi
if ! [[ "${STACK_ENV}" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
  echo "Invalid environment: '${STACK_ENV}'"
  exit 1
fi

# cloud-init runs commands without HOME: ~/.bashrc needs it
HOME="${HOME:-$(getent passwd root | cut -d: -f6)}"
export HOME

_space 1
YELLOWTXT "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
_space 1
YELLOWTXT "BY INSTALLING ANY SOFTWARE AND BY USING ANY CONFIGURATIONS"
YELLOWTXT "PROVIDED BY THIS SCRIPT YOU ACKNOWLEDGE AND AGREE:"
_space 1
YELLOWTXT "ALL SOFTWARE AND ALL CONFIGURATIONS PROVIDED AS IS"
YELLOWTXT "UNSUPPORTED AND WE ARE NOT RESPONSIBLE FOR ANY DAMAGE."
YELLOWTXT "CONFIGURING YOUR OWN SERVER MEANS YOU ARE RESPONSIBLE FOR"
YELLOWTXT "PERMISSIONS, UPGRADES, PATCHES AND SECURITY MONITORING."
_space 1
YELLOWTXT "THIS SCRIPT IS JUST A TEMPLATE AND COULD CONTAIN MISTAKES."
_space 1
YELLOWTXT "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
_space 2
if [ -n "${NONINTERACTIVE}" ]; then
  echo "--non-interactive: terms accepted"
  terms_agreed=true
else
  _echo "[?] Do you agree to these terms ?  [y/n][y]: "
  read terms_agree
  if [ "${terms_agree}" == "y" ]; then
      terms_agreed=true
    else
      echo "Going out."
      _space 1
    exit 1
  fi
fi

echo "Configuring /etc/docker/daemon.json"
mkdir -p /etc/docker/
cat > /etc/docker/daemon.json <<EOF
{
  "userns-remap": "default"
}
EOF

echo "###########################################################################################"
echo "Done! User namespace remapping is now enabled with automatic default configuration."
echo "Docker automatically created the 'dockremap' user and configured /etc/subuid & /etc/subgid."
echo "###########################################################################################"

echo ""
echo "Docker installation"
export DEBIAN_FRONTEND=noninteractive
install -m 0755 -d /etc/apt/keyrings

. /etc/os-release
curl -fsSL https://download.docker.com/linux/${ID}/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} \
  ${VERSION_CODENAME} stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

APT_OPTIONS=()
# no conffile questions without a terminal: keep the local version
[ -z "${NONINTERACTIVE}" ] || APT_OPTIONS=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
apt-get update && apt-get "${APT_OPTIONS[@]}" upgrade -y
apt-get "${APT_OPTIONS[@]}" -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin screen vim syslog-ng-core git ufw apache2-utils acl

echo ""
echo "Update docker compose alias"
echo "alias for docker compose command = [ doco ]"
# ~/.bashrc covers non-login shells too (screen, su without -); login shells source it from ~/.bash_profile
grep -qxF "alias doco='docker compose'" ~/.bashrc 2>/dev/null || echo "alias doco='docker compose'" >> ~/.bashrc
grep -qF '.bashrc' ~/.bash_profile 2>/dev/null || echo '[ -f ~/.bashrc ] && . ~/.bashrc' >> ~/.bash_profile
source ~/.bashrc

echo ""
echo "Create /opt/${BRAND}/docker directory"
mkdir -p /opt/${BRAND}/docker
cd /opt/${BRAND}/docker

echo ""
echo "Clone docker compose configuration"
git clone https://github.com/magenx/Magento-2-docker-configuration.git .

# the master .env (images are built from it) is committed in a platform or per-customer repository,
# only create it when missing
[ -f .env ] || mv .env.template .env
mv .env.secrets.template .env.secrets
# customer settings: .env.customer, custom/php.ini, custom/varnish.vcl (missing ones from their templates)
bash scripts/customer_files.sh

# .env.customer overrides .env for this customer, .env.ENV both for this environment (production has none by default)
ENV_FILES=".env .env.customer"
ENV_OVERRIDE=".env.${STACK_ENV}"
if [ -f "${ENV_OVERRIDE}" ]; then
  ENV_FILES=".env .env.customer ${ENV_OVERRIDE}"
elif [ "${STACK_ENV}" != "production" ]; then
  if [ -n "${NONINTERACTIVE}" ]; then
    YELLOWTXT "--env ${STACK_ENV} needs a committed ${ENV_OVERRIDE}: without it the server would run with the production settings of .env"
    exit 1
  fi
  YELLOWTXT "${ENV_OVERRIDE} is missing: this ${STACK_ENV} server uses the settings of .env, commit ${ENV_OVERRIDE} with its own DOMAIN"
fi
# compose reads them in this order, a later file wins; scripts and new shells get the same through ~/.bashrc
COMPOSE_ENV_FILES="$(tr ' ' ',' <<< "${ENV_FILES}"),.env.secrets"
sed -i '/^export STACK_ENV=/d; /^export COMPOSE_ENV_FILES=/d' ~/.bashrc
echo "export STACK_ENV=${STACK_ENV}" >> ~/.bashrc
echo "export COMPOSE_ENV_FILES=${COMPOSE_ENV_FILES}" >> ~/.bashrc
export STACK_ENV COMPOSE_ENV_FILES

# shellcheck disable=SC2086 # ENV_FILES is a list of file names
[ -n "${NONINTERACTIVE}" ] || vim ${ENV_FILES} .env.secrets

# .env.customer and .env.ENV may only change values read at start, not the ones built into the images
bash scripts/check_env_overrides.sh || { YELLOWTXT "fix the files above, then run: bash scripts/check_env_overrides.sh"; exit 1; }

echo ""
echo "Generating random passwords and paths"
bash scripts/random_generator.sh

echo ""
echo "Install cosign, checks release image signatures with scripts/verify_release.sh,"
echo "and cachetool for scripts/opcache.sh"
bash scripts/install_tools.sh cosign cachetool

echo ""
echo "Generating app web directory"
bash scripts/web_directory.sh

find /opt/${BRAND}/docker -type d -exec chmod 2770 {} \;
find /opt/${BRAND}/docker -type f -exec chmod 660 {} \;
chmod 600 /opt/${BRAND}/docker/.env.secrets

cat > /etc/sysctl.d/99-docker-maxkeys.conf <<EOF
# Session key quota fixes for Docker
kernel.keys.root_maxkeys=2000000
kernel.keys.root_maxbytes=20000000
kernel.keys.maxkeys=2000000
kernel.keys.maxbytes=20000000
EOF

sysctl -p /etc/sysctl.d/99-docker-maxkeys.conf
