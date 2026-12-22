# syntax = docker/dockerfile:labs

ARG VARNISH_IMAGE
ARG VARNISH_DEV_IMAGE

FROM ${VARNISH_DEV_IMAGE} AS build
USER root

# No secret and no timezone in the image: the image is the same for every customer.
# -S /etc/varnish/runtime/secret (VARNISH_SECRET) is written by the runtime-config service at start,
# /etc/varnish/custom.vcl is the customer's custom/varnish.vcl (bind mount), compose sets TZ,
# zoneinfo is copied into the runtime image below.

# vmod_dynamic for default.vcl (import dynamic): not in the DHI varnish package, built against it here.
# The libvmod-dynamic branch follows varnishd major.minor (9.1), VMOD_DYNAMIC_BRANCH overrides it.
# The package ships varnishapi.pc and vmodtool.py but not varnish.m4, taken from the same varnish tag.
ARG VMOD_DYNAMIC_BRANCH=

RUN <<EOF
  set -eux
  apt-get update
  apt-get install -y --no-install-recommends \
    git ca-certificates curl autoconf automake libtool make pkg-config python3 python3-docutils tzdata
  version="$(varnishd -V 2>&1 | grep -oE 'varnish-[0-9]+\.[0-9]+\.[0-9]+' | head -n1 | cut -d- -f2)"
  aclocal_dir="$(pkg-config --variable=datarootdir varnishapi)/aclocal"
  if [ ! -f "${aclocal_dir}/varnish.m4" ]; then
    mkdir -p "${aclocal_dir}"
    curl -fsSL "https://raw.githubusercontent.com/varnish/varnish/varnish-${version}/varnish.m4" -o "${aclocal_dir}/varnish.m4"
  fi
  git clone --depth 1 --branch "${VMOD_DYNAMIC_BRANCH:-${version%.*}}" https://github.com/nigoroll/libvmod-dynamic.git /src/dynamic
  cd /src/dynamic
  ./bootstrap
  make -j"$(nproc)"
  vmoddir="$(pkg-config --variable=vmoddir varnishapi)"
  install -D -m 644 src/.libs/libvmod_dynamic.so "/out${vmoddir}/libvmod_dynamic.so"
  ldd "/out${vmoddir}/libvmod_dynamic.so"
EOF

FROM ${VARNISH_IMAGE}

COPY --chmod=644 config/ /etc/varnish/
COPY --from=build /usr/share/zoneinfo /usr/share/zoneinfo
COPY --from=build /out/ /
