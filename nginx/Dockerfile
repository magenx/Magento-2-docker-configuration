# syntax = docker/dockerfile:labs

ARG NGINX_IMAGE
ARG NGINX_DEV_IMAGE
FROM ${NGINX_DEV_IMAGE} AS build

ARG BRAND
ARG PHP_USER
ARG PHP_FPM
ARG TIMEZONE
ARG PROFILER
ARG RESOLVER
ARG MAGENTO_ROOT_PATH
ARG ADMIN_PATH
ARG CURRENT_SYMLINK

# Install build essential
RUN <<EOF
  set -e
  apt-get update
  apt-get install -y --no-install-recommends \
  build-essential gzip git wget libzstd-dev libpcre2-dev zlib1g-dev
  rm -rf /var/lib/apt/lists/*
EOF

# Build workdir
WORKDIR /build

# Download nginx version and build module
RUN <<EOF
  set -e
  wget https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz
  ls -ltra
  tar -xzf nginx-${NGINX_VERSION}.tar.gz
  
  git clone --no-checkout https://github.com/myguard-labs/nginx-zstd-module.git
  cd nginx-zstd-module
  git checkout e76020af03f8de500695719344e00309b2e04fc7
  
  cd /build/nginx-${NGINX_VERSION}
  ./configure --with-compat --add-dynamic-module=/build/nginx-zstd-module
  make -j"$(nproc)" modules
EOF

# Copy modules
RUN <<EOF
  set -e
  ls -la /build/nginx-${NGINX_VERSION}/objs/*.so
  ldd /build/nginx-${NGINX_VERSION}/objs/ngx_http_zstd_filter_module.so
  MULTIARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
  mkdir -p /out/modules /out/lib/${MULTIARCH}
  cp /build/nginx-${NGINX_VERSION}/objs/ngx_http_zstd_filter_module.so /out/modules/
  cp -a /usr/lib/${MULTIARCH}/libzstd.so* /out/lib/${MULTIARCH}/
EOF

# Build nginx configurations
COPY ./templates /tmp/templates
RUN <<EOF
  set -e
  mkdir -p ${MAGENTO_ROOT_PATH}
  ln -snf /usr/share/zoneinfo/${TIMEZONE} /etc/localtime && echo ${TIMEZONE} > /etc/timezone

  export MAGENTO_ROOT_PATH="${MAGENTO_ROOT_PATH}/${CURRENT_SYMLINK}"
  find /tmp/templates -name "*.template" -type f | while read template; do
    relative_path="${template#/tmp/templates/}";
    target_file="/etc/nginx/${relative_path%.template}";
    target_dir=$(dirname "$target_file");
    mkdir -p "$target_dir";
    # DOMAIN is not rendered here: it differs per environment, compose renders it at up (runtime/*.conf, nginx-runtime volume)
    envsubst '${BRAND} ${PHP_FPM} ${TIMEZONE} ${PROFILER} ${RESOLVER} ${MAGENTO_ROOT_PATH} ${ADMIN_PATH}' \
    < "$template" > "$target_file";
    echo "Processed: $template -> $target_file";
  done
  
  # enable every server block in sites-available
  for site in /etc/nginx/sites-available/*.conf; do
    ln -snf "${site}" "/etc/nginx/sites-enabled/$(basename "${site}")"
  done
  
  rm -rf /tmp/templates

  sed -i 's,\(/var\)\{0\,1\}/run/nginx.pid,/tmp/nginx.pid,' /etc/nginx/nginx.conf
  sed -i '/user  nginx;/d' /etc/nginx/nginx.conf
EOF


# Final runtime
FROM ${NGINX_IMAGE}
# Copy all libs and configurations
COPY --from=build /out/modules/ /usr/lib/nginx/modules/
COPY --from=build /out/lib/ /usr/lib/
COPY --from=build /etc/nginx /etc/nginx
