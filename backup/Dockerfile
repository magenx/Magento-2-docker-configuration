# syntax = docker/dockerfile:labs

# -----------------------------------------------------------------------------------------------------------------------
#  backup (profile "backup", README "Backups"): the DHI mariadb runtime image, for mariadb-dump and mariadb-binlog
#  of the same version as the server, with restic and backup.sh. Runs as mysql (65532), like the server.
# -----------------------------------------------------------------------------------------------------------------------
ARG GO_DEV_IMAGE
ARG MARIADB_IMAGE

# ---------------------------------------------------------------------
#  restic, built from source with the DHI Go toolchain:
#  Go security fixes arrive with a repin of GO_DEV_IMAGE, not with an upstream release.
#  The tag must resolve to RESTIC_COMMIT, modules are checked against go.sum. RESTIC_GO_UPDATES: module@version of
#  dependencies with a security fix that restic has not released yet (checked against the Go checksum database).
# ---------------------------------------------------------------------
FROM ${GO_DEV_IMAGE} AS restic

ARG RESTIC_VERSION
ARG RESTIC_COMMIT
ARG RESTIC_GO_UPDATES

WORKDIR /src
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build <<EOT
  set -e
  git clone --quiet --depth 1 --branch "${RESTIC_VERSION}" https://github.com/restic/restic.git .
  commit=$(git rev-parse HEAD)
  [ "${commit}" = "${RESTIC_COMMIT}" ] || { echo "restic: ${RESTIC_VERSION} is ${commit}, expected ${RESTIC_COMMIT}"; exit 1; }
  export CGO_ENABLED=0
  # shellcheck disable=SC2086 # a list of module@version
  [ -z "${RESTIC_GO_UPDATES}" ] || go get ${RESTIC_GO_UPDATES}
  export GOFLAGS=-mod=readonly
  go mod download
  go mod verify
  mkdir -p /out /cache
  go build -trimpath -ldflags "-s -w" -o /out/restic ./cmd/restic
  /out/restic version
EOT

FROM ${MARIADB_IMAGE}

COPY --from=restic /out/restic /usr/local/bin/restic
COPY --chmod=0755 backup.sh /usr/local/bin/backup.sh
# the backup volume: state, restic cache, restore staging. An empty named volume takes this owner.
COPY --from=restic --chown=65532:65532 /cache /var/cache/backup

ENTRYPOINT ["backup.sh"]
CMD ["run"]
