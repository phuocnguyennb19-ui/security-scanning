# PostgreSQL for SonarQube. Pinned by version only; OS packages upgraded at build time so fixable
# Alpine CVEs are patched without waiting for a new upstream tag.
FROM postgres:17.12-alpine3.24

USER 0
# gosu is only used by the entrypoint to drop from root. The container runs as postgres (uid 70)
# from the start, so the binary is dead weight and carries Go stdlib CVEs: remove it.
RUN apk upgrade --no-cache \
 && rm -f /usr/local/bin/gosu

USER 70:70
