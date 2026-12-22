# syntax = docker/dockerfile:labs

# =====================================================================
#  Single build definition for: php-fpm | magento cli | cron
#  Select with  build.target: php | magento | cron
# =====================================================================

# Global images ARG
ARG PHP_DEV_IMAGE
ARG PHP_FPM_IMAGE
ARG PHP_IMAGE
ARG PIE_IMAGE
ARG BUSYBOX_IMAGE
ARG COMPOSER_IMAGE
ARG GO_DEV_IMAGE

# ---------------------------------------------------------------------
#  Tool images
# ---------------------------------------------------------------------
FROM ${PIE_IMAGE}      AS pie
FROM ${BUSYBOX_IMAGE}  AS busybox
FROM ${COMPOSER_IMAGE} AS composer

# ---------------------------------------------------------------------
#  supercronic for the cron target, built from source with the DHI Go toolchain:
#  Go security fixes arrive with a repin of GO_DEV_IMAGE, not with an upstream release.
#  The tag must resolve to SUPERCRONIC_COMMIT, modules are checked against go.sum.
# ---------------------------------------------------------------------
FROM ${GO_DEV_IMAGE} AS supercronic

ARG SUPERCRONIC_VERSION
ARG SUPERCRONIC_COMMIT

WORKDIR /src
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build <<EOF
  set -e
  git clone --quiet --depth 1 --branch "${SUPERCRONIC_VERSION}" https://github.com/aptible/supercronic.git .
  commit=$(git rev-parse HEAD)
  [ "${commit}" = "${SUPERCRONIC_COMMIT}" ] || { echo "supercronic: ${SUPERCRONIC_VERSION} is ${commit}, expected ${SUPERCRONIC_COMMIT}"; exit 1; }
  export CGO_ENABLED=0 GOFLAGS=-mod=readonly
  go mod download
  go mod verify
  mkdir -p /out
  go build -trimpath -ldflags "-s -w -X main.Version=${SUPERCRONIC_VERSION}" -o /out/supercronic .
  /out/supercronic -version
EOF

# ---------------------------------------------------------------------
#  SHARED BUILDER php compiled once, consumed by all three targets
# ---------------------------------------------------------------------
FROM ${PHP_DEV_IMAGE} AS build

ARG PHP_EXTENSION
# Platform images: extensions built into every image but loaded only where a customer enables them
# (extension=NAME in custom/php.ini, read at start through conf.d/zzz-runtime.ini)
ARG PHP_EXTENSION_OPTIONAL
# extra apt -dev packages the optional extensions need to compile, runtime libraries are collected below
ARG PHP_BUILD_PACKAGES

# Build dependencies for Magento extensions
RUN <<EOF
  set -e
  apt-get update
  apt --fix-broken install -y
  apt-get install -y --no-install-recommends \
  tzdata \
  wget \
  unzip \
  git \
  automake \
  gettext-base \
  build-essential \
  libjpeg-dev \
  libwebp-dev \
  libfreetype-dev \
  libpng-dev \
  libavif-dev \
  libxslt1.1 \
  libargon2-dev \
  default-libmysqlclient-dev \
  libxslt1-dev \
  libzip-dev \
  libcurl4-openssl-dev \
  libicu-dev \
  libonig-dev \
  libpcre2-dev \
  libssl-dev \
  libxml2-dev \
  liblz4-dev \
  zlib1g-dev \
  ${PHP_BUILD_PACKAGES}
EOF

SHELL ["/bin/bash", "-c"]

WORKDIR ${PHP_SRC_DIR}

ARG PHP_CONFIGURE="./configure --with-php-config=${PHP_PREFIX}/bin/php-config"
ARG PHP_GD="--with-freetype --with-jpeg --with-webp --with-avif"
ARG PHP_XSL="--with-xsl"
ARG PHP_ZIP="--with-libzip"

# Compile extensions from PHP source, the optional ones without their conf.d ini (not loaded)
RUN <<EOF
  set -e
  for ext in ${PHP_EXTENSION} ${PHP_EXTENSION_OPTIONAL}; do
    echo "=== Building $ext ==="
    if [ -d "ext/$ext" ]; then
      cd "ext/$ext"
      extension="PHP_${ext^^}"
      options="${!extension}"
      phpize
      ${PHP_CONFIGURE} $options
      make
      make install
      if [[ " ${PHP_EXTENSION} " == *" ${ext} "* ]]; then
        php_api_version=$(php -i | grep "PHP API =" | awk '{print $NF}')
        echo "extension=${PHP_PREFIX}/lib/php/extensions/no-debug-non-zts-${php_api_version}/${ext}.so" \
          > ${PHP_INI_DIR}/conf.d/${ext}.ini
      fi
      cd ${PHP_SRC_DIR}
      echo "=== Built $ext ==="
    else
      echo "=== $ext not in source ==="
      exit 1
    fi
  done
EOF

ARG PIE_MODULES
COPY --from=pie /pie /usr/local/bin/pie
RUN --mount=type=secret,id=github_token <<EOF
  set -e
  # GitHub API token for the release lookups of PIE (Composer auth), a build secret: in no layer and no cache key.
  # Without it the anonymous limit of 60 calls an hour per runner IP applies
  [ ! -s /run/secrets/github_token ] || export COMPOSER_AUTH="{\"github-oauth\":{\"github.com\":\"$(cat /run/secrets/github_token)\"}}"
  for pie_module in ${PIE_MODULES}; do
    phpredis=' --enable-redis-igbinary --enable-redis-lz4 --with-liblz4=/usr/'
    # vendor part as a variable name: "open-telemetry" -> open_telemetry
    pie_module_options="${pie_module%/*}"
    pie_module_options="${pie_module_options//-/_}"
    pie install "$pie_module" ${!pie_module_options}
  done
EOF

# Optional PIE extensions: built, then the ini PIE wrote is removed, so php loads exactly what it loaded before
ARG PIE_MODULES_OPTIONAL
RUN --mount=type=secret,id=github_token <<EOF
  set -e
  [ -n "${PIE_MODULES_OPTIONAL// /}" ] || exit 0
  # GitHub API token for the release lookups of PIE (Composer auth), a build secret: in no layer and no cache key.
  # Without it the anonymous limit of 60 calls an hour per runner IP applies
  [ ! -s /run/secrets/github_token ] || export COMPOSER_AUTH="{\"github-oauth\":{\"github.com\":\"$(cat /run/secrets/github_token)\"}}"

  ls -1 ${PHP_INI_DIR}/conf.d/ > /tmp/conf.d.before
  php -m > /tmp/modules.before
  for pie_module in ${PIE_MODULES_OPTIONAL}; do
    pie_module_options="${pie_module%/*}"
    pie_module_options="${pie_module_options//-/_}"
    pie install "$pie_module" ${!pie_module_options}
  done
  comm -13 /tmp/conf.d.before <(ls -1 ${PHP_INI_DIR}/conf.d/) | while read -r ini; do
    echo "=== optional, not loaded: ${ini}: $(cat "${PHP_INI_DIR}/conf.d/${ini}")"
    rm -f "${PHP_INI_DIR}/conf.d/${ini}"
  done
  php -m | diff /tmp/modules.before - || { echo "PIE_MODULES_OPTIONAL: an extension is still loaded"; exit 1; }
  rm -f /tmp/conf.d.before /tmp/modules.before
EOF

# Collect runtime shared libraries pulled in by the compiled extensions
RUN <<EOF
  set -e
  MULTIARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
  LIBDIR="/tmp/runtime-libs/${MULTIARCH}"
  mkdir -p "${LIBDIR}"
  copy_deps() {
    for file in "$@"; do
      if [ -f "$file" ]; then
        ldd "$file" 2>/dev/null | grep "=> /" | awk '{print $3}' | while read dep; do
          # skip glibc, the runtime image ships its own
          case "$(basename "$dep")" in
            libc.so.*|libm.so.*|libmvec.so.*|libpthread.so.*|libdl.so.*|librt.so.*|libresolv.so.*|libutil.so.*|libanl.so.*|ld-linux*.so.*) continue ;;
          esac
          if [ -f "$dep" ] && [ ! -f "${LIBDIR}/$(basename "$dep")" ]; then
            cp "$dep" "${LIBDIR}/" 2>/dev/null || true
          fi
        done
      fi
    done
  }
  for so_file in ${PHP_PREFIX}/lib/php/extensions/no-debug-non-zts-*/*.so; do
    copy_deps "$so_file"
  done
  for lib in \
      /usr/lib/${MULTIARCH}/libgcrypt*.so* \
      /usr/lib/${MULTIARCH}/libgpg-error*.so* \
      /usr/lib/${MULTIARCH}/libbz2*.so*; do
      cp $lib "${LIBDIR}/" 2>/dev/null || true
  done
EOF

# Shared across all targets: per customer php settings, read at start
# MAGENTO_ROOT_PATH, TIMEZONE and the customer's php settings are not built in: compose passes them at start.
# zzz-runtime.ini is loaded last, after zz_override.ini and zz-cli-override.ini, so its values win.
# It points at the customer's custom/php.ini (bind mount): php skips it when it is missing.
RUN <<EOF
  set -e
  ln -s /etc/php/runtime/runtime.ini ${PHP_INI_DIR}/conf.d/zzz-runtime.ini
EOF

# ---------------------------------------------------------------------
#  PER-TARGET BUILD STAGES
# ---------------------------------------------------------------------
# adminer: the MySQL-only single-file release (checksum pinned in .env) and its php-fpm pool config.
# The runtime is the php image itself (pdo_mysql, runtime libs, zoneinfo), see target adminer below.
FROM build AS build-adminer

ARG ADMINER_VERSION
ARG ADMINER_SHA256

COPY config/adminer/ /tmp/adminer-conf/

RUN <<EOF
  set -e
  stage=/tmp/adminer
  mkdir -p ${stage}/www ${stage}/etc/php-fpm.d
  wget -q -O ${stage}/www/index.php \
    "https://github.com/vrana/adminer/releases/download/v${ADMINER_VERSION}/adminer-${ADMINER_VERSION}-mysql-en.php"
  echo "${ADMINER_SHA256}  ${stage}/www/index.php" | sha256sum -c -
  envsubst '${PHP_PREFIX}' < /tmp/adminer-conf/php-fpm.conf > ${stage}/etc/php-fpm.conf
  # ${TIMEZONE} stays: php-fpm reads it from its environment at start
  install -m 644 /tmp/adminer-conf/www.conf ${stage}/etc/php-fpm.d/www.conf
  chmod -R a+rX,go-w ${stage}
EOF

# php
FROM build AS build-php

ARG DHI_STACK_UID

COPY config/fpm/ /tmp/fpm/

# ${MAGENTO_ROOT_PATH}, ${CURRENT_SYMLINK} and ${TIMEZONE} stay in the configs: php-fpm reads them from its environment at start
RUN <<EOF
  set -e
  mkdir -p ${PHP_PREFIX}/etc/php-fpm.d
  envsubst '${DHI_STACK_UID} ${PHP_PREFIX}' < /tmp/fpm/www.conf     > ${PHP_PREFIX}/etc/php-fpm.d/www.conf
  envsubst '${DHI_STACK_UID} ${PHP_PREFIX}' < /tmp/fpm/php-fpm.conf > ${PHP_PREFIX}/etc/php-fpm.conf
  install -m 644 /tmp/fpm/zz_override.ini ${PHP_INI_DIR}/conf.d/zz_override.ini
  touch ${PHP_PREFIX}/etc/php-fpm.d/{zz-docker.conf,docker.conf}
EOF

# magento
FROM build AS build-magento

COPY config/cli/ /tmp/cli/

RUN <<EOF
  set -e
  # ${TIMEZONE} stays: php reads it from its environment at start
  install -m 644 /tmp/cli/zz-cli-override.ini ${PHP_INI_DIR}/conf.d/zz-cli-override.ini

  # n98-magerun2 — failure here fails the build
  mkdir -p /usr/local/bin/
  curl -sS -O https://files.magerun.net/n98-magerun2.phar
  curl -sS -o n98-magerun2.phar.sha256 "https://files.magerun.net/sha256.php?file=n98-magerun2.phar"
  shasum -a 256 -c n98-magerun2.phar.sha256
  mv n98-magerun2.phar /usr/local/bin/n98-magerun2
  chmod +x /usr/local/bin/n98-magerun2
  rm n98-magerun2.phar.sha256
EOF

# cron
FROM build AS build-cron

COPY config/cli/ /tmp/cli/

RUN <<EOF
  set -e
  # ${TIMEZONE} stays: php reads it from its environment at start
  install -m 644 /tmp/cli/zz-cli-override.ini ${PHP_INI_DIR}/conf.d/zz-cli-override.ini
EOF

# =====================================================================
#  RUNTIME: php (service php)
# =====================================================================
FROM ${PHP_FPM_IMAGE} AS php

COPY --from=build-php ${PHP_PREFIX}/lib/php/extensions/     ${PHP_PREFIX}/lib/php/extensions/
COPY --from=build-php ${PHP_PREFIX}/etc/php-fpm.d/          ${PHP_PREFIX}/etc/php-fpm.d/
COPY --from=build-php ${PHP_PREFIX}/etc/php-fpm.conf        ${PHP_PREFIX}/etc/php-fpm.conf
COPY --from=build-php ${PHP_INI_DIR}/conf.d/                ${PHP_INI_DIR}/conf.d/
COPY --from=build-php /usr/share/zoneinfo                   /usr/share/zoneinfo
COPY --from=build-php /tmp/runtime-libs/                    /usr/lib/

# =====================================================================
#  RUNTIME: adminer (service adminer, profile adminer), php-fpm on :9000
#  The php image with the Adminer file and its own pool in place of the Magento pool
# =====================================================================
FROM php AS adminer

COPY --from=build-adminer /tmp/adminer/etc/php-fpm.conf     ${PHP_PREFIX}/etc/php-fpm.conf
COPY --from=build-adminer /tmp/adminer/etc/php-fpm.d/www.conf ${PHP_PREFIX}/etc/php-fpm.d/www.conf
COPY --from=build-adminer /tmp/adminer/www/                 /var/www/adminer/

WORKDIR /var/www/adminer

# =====================================================================
#  RUNTIME: shared base for magento + cron
# =====================================================================
FROM ${PHP_IMAGE} AS magento-base

COPY --from=build ${PHP_PREFIX}/lib/php/extensions/ ${PHP_PREFIX}/lib/php/extensions/
COPY --from=build /usr/share/zoneinfo               /usr/share/zoneinfo
COPY --from=build /tmp/runtime-libs/                /usr/lib/

COPY --from=busybox /bin/busybox /bin/busybox
COPY --from=busybox /bin/sh      /bin/sh

# =====================================================================
#  RUNTIME: cron  (service cron)
# =====================================================================
FROM magento-base AS cron

COPY --from=build-cron ${PHP_INI_DIR}/conf.d/                       ${PHP_INI_DIR}/conf.d/
COPY --chmod=644 config/cron/crontab                                /etc/crontab
COPY --from=supercronic /out/supercronic                            /usr/local/bin/supercronic

# =====================================================================
#  RUNTIME: magento  (service magento) default target
# =====================================================================
FROM magento-base AS magento

COPY --chmod=755 --from=build-magento /tmp/cli/entrypoint.sh      /entrypoint.sh

COPY --from=build-magento ${PHP_INI_DIR}/conf.d/          ${PHP_INI_DIR}/conf.d/
COPY --from=build-magento /usr/local/bin/n98-magerun2     /usr/local/bin/n98-magerun2

COPY --from=composer  /usr/local/bin/composer.phar    /usr/local/bin/composer

# more busybox tools
COPY --from=busybox /bin/ls    /bin/ls
COPY --from=busybox /bin/cat   /bin/cat
COPY --from=busybox /bin/echo  /bin/echo
COPY --from=busybox /bin/unzip /bin/unzip
COPY --from=busybox /bin/tar   /bin/tar
COPY --from=busybox /bin/env   /bin/env
