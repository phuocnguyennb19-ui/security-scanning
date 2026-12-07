#!/usr/bin/env bash
# Operate the SonarQube stack on its VM. Run from anywhere; uses this folder's .env.
#   check    render compose, lint the Dockerfile, Trivy gate on both images (honours .trivyignore.yaml)
#   build    build sonarqube/postgres:$SONAR_STACK_TAG, then check
#   backup   pg_dump of the running database into backups/ (do this before every upgrade)
#   up       start or update the stack and wait until healthy; records the release in .deploy-history
#   status   container state and SonarQube's /api/system/status
set -euo pipefail

cd "$(dirname "$0")/.."
[ -f .env ] || { echo ".env missing: copy .env.example and fill it in" >&2; exit 1; }

env_value() { sed -n "s/^$1=//p" .env | tail -n1; }
STACK_TAG=$(env_value SONAR_STACK_TAG)
SQ_VERSION=$(env_value SONARQUBE_VERSION)
BIND=$(env_value LOCAL_BIND)
GATE=HIGH,CRITICAL

check() {
  docker compose config --quiet
  hadolint image/postgres.dockerfile
  for image in "sonarqube/postgres:${STACK_TAG}" "sonarqube:${SQ_VERSION}"; do
    echo "trivy gate: ${image}"
    trivy image --quiet --ignorefile .trivyignore.yaml --severity "$GATE" --ignore-unfixed \
      --exit-code 1 --format table "$image"
  done
}

build() {
  docker compose build --pull db
  docker compose pull sonarqube
  check
}

backup() {
  mkdir -p backups
  local file
  file="backups/sonarqube-$(date +%Y%m%d-%H%M%S)-${SQ_VERSION}.dump"
  docker compose exec -T db pg_dump -U sonar -d sonarqube -Fc > "$file"
  chmod 600 "$file"
  echo "backup written: ${file} ($(du -h "$file" | cut -f1))"
}

up() {
  check
  docker compose up -d --wait --wait-timeout 600
  echo "$(date -u +%FT%TZ) SONAR_STACK_TAG=${STACK_TAG} SONARQUBE_VERSION=${SQ_VERSION}" >> .deploy-history
  status
}

status() {
  docker compose ps
  curl -fsS "http://${BIND:-127.0.0.1}:9000/api/system/status"
  echo
}

case "${1:-}" in
  check | build | backup | up | status) "$1" ;;
  *)
    echo "usage: $0 check|build|backup|up|status" >&2
    exit 2
    ;;
esac
