# syntax = docker/dockerfile:labs

ARG NGINX_IMAGE
ARG NGINX_DEV_IMAGE
FROM ${NGINX_DEV_IMAGE} AS build

ARG PHP_FPM
ARG RESOLVER

# Install build essential
RUN <<EOF
  set -e
  apt-get update
  apt-get install -y --no-install-recommends \
  build-essential gzip git wget libzstd-dev libpcre2-dev zlib1g-dev tzdata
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
  git checkout 58bda8798c2735cadb5aa36695bab9a5e5e2fbd5
  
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
  find /tmp/templates -name "*.template" -type f | while read template; do
    relative_path="${template#/tmp/templates/}";
    target_file="/etc/nginx/${relative_path%.template}";
    target_dir=$(dirname "$target_file");
    mkdir -p "$target_dir";
    # DOMAIN, PROFILER and MAGENTO_ROOT_PATH are not rendered here: they differ per project or
    # environment, or are secrets; compose renders them at up (runtime/*.conf, nginx-runtime volume, runtime-config).
    # No timezone either: compose sets TZ, zoneinfo is copied into the runtime image.
    envsubst '${PHP_FPM} ${RESOLVER}' \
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
COPY --from=build /usr/share/zoneinfo /usr/share/zoneinfo
