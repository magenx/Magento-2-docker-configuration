#!/bin/bash
# The image registry of the release workflows (release.yml, image-scan.yml), written to GITHUB_ENV:
#   IMAGE_REGISTRY  variable IMAGE_REGISTRY, default ghcr.io/<repository owner>: images ${IMAGE_REGISTRY}/${BRAND}-<service>
#   REGISTRY_HOST   its host, the docker login of the jobs
# Docker Hub: IMAGE_REGISTRY=docker.io/<namespace> (Docker Hub has one level below the namespace), variable
# REGISTRY_USERNAME and secret REGISTRY_PASSWORD, an access token that may push to the namespace's repositories.
# ghcr.io takes the workflow token when REGISTRY_PASSWORD is not set.
# The stack bundle (DEPUTY_OCI_REPOSITORY) is on the same registry: deputy pulls it with the login of the images.
# Input (environment): IMAGE_REGISTRY_VAR, DEPUTY_OCI_REPOSITORY, REGISTRY_USERNAME, HAS_REGISTRY_PASSWORD (true or
# false), GITHUB_REPOSITORY_OWNER, GITHUB_ENV.
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }

registry="${IMAGE_REGISTRY_VAR:-ghcr.io/${GITHUB_REPOSITORY_OWNER,,}}"
[[ "${registry}" =~ ^[a-z0-9.-]+(:[0-9]+)?/[a-z0-9._/-]+$ && "${registry}" != */ ]] \
  || die "IMAGE_REGISTRY must be <registry host>/<namespace>, e.g. ghcr.io/acme or docker.io/acme: ${registry}"
host="${registry%%/*}"
[[ "${host}" == *.* || "${host}" == *:* || "${host}" == localhost ]] \
  || die "IMAGE_REGISTRY must start with the registry host, e.g. docker.io/${registry}"
case "${host}" in
  docker.io | index.docker.io | registry-1.docker.io)
    host="docker.io"
    [[ "${registry#*/}" != */* ]] || die "Docker Hub has no nested repositories: IMAGE_REGISTRY=docker.io/<namespace>, not ${registry}"
    ;;
esac
if [ "${host}" != "ghcr.io" ] && { [ -z "${REGISTRY_USERNAME:-}" ] || [ "${HAS_REGISTRY_PASSWORD:-false}" != "true" ]; }; then
  die "${host}: set variable REGISTRY_USERNAME and secret REGISTRY_PASSWORD (a token that may push to ${registry})"
fi
if [ -n "${DEPUTY_OCI_REPOSITORY:-}" ]; then
  bundle_host="${DEPUTY_OCI_REPOSITORY%%/*}"
  case "${bundle_host}" in index.docker.io | registry-1.docker.io) bundle_host="docker.io" ;; esac
  [ "${bundle_host}" = "${host}" ] \
    || die "DEPUTY_OCI_REPOSITORY ${DEPUTY_OCI_REPOSITORY} must be on the image registry ${host}: deputy pulls the bundle with the login of the images"
fi
{
  echo "IMAGE_REGISTRY=${registry}"
  echo "REGISTRY_HOST=${host}"
} >> "${GITHUB_ENV}"
echo "image registry ${registry} (login ${host})"
