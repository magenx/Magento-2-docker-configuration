# syntax = docker/dockerfile:labs

ARG OPENSEARCH_IMAGE
ARG OPENSEARCH_DEV_IMAGE

FROM ${OPENSEARCH_DEV_IMAGE} AS build
USER root
RUN <<EOF
/usr/share/opensearch/bin/opensearch-plugin install --batch analysis-icu
/usr/share/opensearch/bin/opensearch-plugin install --batch analysis-phonetic
EOF

# ---------------------------------------------------------------------
#  No security plugin: OpenSearch holds the Magento catalog index only (public product data, rebuilt by
#  indexer:reindex) and is reachable on the backend network by php, magento and cron only, which hold the
#  database password anyway. No TLS certificates, keys or passwords in the image: the image is the same
#  for every project. The demo installer stays off (DISABLE_INSTALL_DEMO_CONFIG in docker-compose.yml).
# ---------------------------------------------------------------------
RUN <<EOF
  set -e
  cd /usr/share/opensearch/config
  cat >> opensearch.yml <<YML

plugins.security.disabled: true
YML
  # opensearch creates the keystore on start if missing, config is read-only at runtime
  [ -f opensearch.keystore ] || /usr/share/opensearch/bin/opensearch-keystore create
EOF

FROM ${OPENSEARCH_IMAGE}

ARG DHI_STACK_UID

COPY --from=build /usr/share/opensearch/plugins /usr/share/opensearch/plugins
COPY --from=build --chmod=0400 \
  /usr/share/opensearch/config/opensearch.yml \
  /usr/share/opensearch/config/
COPY --from=build --chmod=0600 \
  /usr/share/opensearch/config/opensearch.keystore /usr/share/opensearch/config/

# dhi opensearch runs as uid 1000, compose runs it as DHI_STACK_UID like the rest of the stack
SHELL ["/bin/bash", "-c"]
# numeric uid, the dhi runtime image has no root entry in /etc/passwd
USER 0:0
# plugins keep the dhi file modes, some jars are readable by uid 1000 only: make them readable, not writable
RUN <<EOF
  set -e
  chmod -R a+rX /usr/share/opensearch/plugins
  chown -R ${DHI_STACK_UID}:${DHI_STACK_UID} \
    /usr/share/opensearch/config \
    /usr/share/opensearch/data \
    /usr/share/opensearch/logs
EOF
