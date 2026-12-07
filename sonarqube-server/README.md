# sonarqube-server

SonarQube Community Build + PostgreSQL with Docker Compose on one Linux VM, behind an OpenResty
gateway. The CI templates that send analyses to it are at the root of this repository.

```
compose.yml               sonarqube (Community Build) + db (PostgreSQL 17)
image/postgres.dockerfile postgres:17.12-alpine3.24 + apk upgrade, gosu removed, runs as uid 70
.env.example              stack variables (copy to .env, chmod 600)
.trivyignore.yaml         CVE exceptions for the stack's images (each with expired_at)
scripts/deploy.sh         check | build | backup | up | status
```

`.env`, `backups/` and `.deploy-history` are never committed (`.gitignore`).

## Versions (checked 2026-12-04)

| Component | Image | Notes |
|---|---|---|
| SonarQube | `sonarqube:26.12.0.136340-community` | Ubuntu 24.04, 0 fixable HIGH/CRITICAL OS CVEs; 2 vendored jars, see *CVE exceptions* |
| PostgreSQL | `sonarqube/postgres:<SONAR_STACK_TAG>` built from `postgres:17.12-alpine3.24` | upstream: 14 HIGH in Alpine + 26 in gosu → after build: 0 |

Pinned by version, not by digest. To upgrade: change the tag in `.env`, then `scripts/deploy.sh build`
(runs the Trivy gate).

## Setting up the server

VM prerequisites (Elasticsearch inside SonarQube will not start without them):

```bash
sudo sysctl -w vm.max_map_count=524288 fs.file-max=131072
printf 'vm.max_map_count=524288\nfs.file-max=131072\n' | sudo tee /etc/sysctl.d/99-sonarqube.conf
```

RAM: ~4 GB for sonarqube + 1 GB for db. The OpenResty stack must run first (it creates the `gateway`
network). `scripts/deploy.sh check` needs `docker`, `hadolint` and `trivy` on the VM.

```bash
cp .env.example .env && chmod 600 .env    # fill in SONAR_DB_PASSWORD, SONAR_PUBLIC_URL
scripts/deploy.sh build                   # build db, pull sonarqube, Trivy gate
scripts/deploy.sh up                      # up -d --wait (first start ~3-5 minutes)
scripts/deploy.sh status
```

OpenResty proxies `https://sonarqube.<domain>` → `http://sonarqube:9000` (same `gateway` network).
The UI is also on `127.0.0.1:9000` on the VM (use an SSH tunnel when needed).

## First-time configuration (UI)

1. Log in as `admin` / `admin` and change the password immediately.
2. *Administration → Security*: enable **Force user authentication**; set *Maximum allowed lifetime
   of tokens* (e.g. 90 days); connect GitLab/GitHub OAuth or SAML for people if available.
3. *Quality Gates*: use **Sonar way** (blocks new code with bugs, vulnerabilities or unreviewed
   hotspots, coverage < 80%, duplication > 3%), or copy it into a custom gate to relax coverage at first.
4. Create a technical user `ci-scanner` (local, not an admin) with *Execute Analysis* + *Create
   Projects*. **Log in as `ci-scanner`** (*My Account → Security*) to create a **Global Analysis
   Token** with an expiry date: SonarQube refuses to let an admin generate this token type for
   another user ("A Global Analysis Token cannot be generated for another user", checked 2026-12-07
   on 26.12.0.136340). How to hand the token to GitLab/GitHub: see the root README.

Recommended on OpenResty: allow only the runners' IPs to call `/api/ce/submit` (the endpoint that
receives analyses), so a leaked token is useless elsewhere. Community Build has no audit log: the
gateway access log is the main source for investigations.

## CVE exceptions of the stack

`.trivyignore.yaml` (expires 2027-03-04), used by `scripts/deploy.sh check`:

| CVE | Component | Reason |
|---|---|---|
| CVE-2026-102554 (HIGH) | guava 32.0.1 in the x-pack-security module of the embedded Elasticsearch | vendored, no patched community image yet; Elasticsearch listens on loopback only |
| CVE-2024-41909 (HIGH) | mina-sshd shaded into `sonar-scanner-engine` | the server only serves this jar for scanners to download; it does not run in the container |

These are accepted risks, not false positives: re-check them on every `SONARQUBE_VERSION` bump.

## Upgrade and rollback

Bumping `SONARQUBE_VERSION` **migrates the database one way**: going back is not just a tag change.

```bash
scripts/deploy.sh backup          # backups/sonarqube-<time>-<version>.dump (chmod 600)
# edit SONARQUBE_VERSION (and/or SONAR_STACK_TAG) in .env
scripts/deploy.sh build && scripts/deploy.sh up
```

Rollback:

- Only `SONAR_STACK_TAG` changed (db image): put the previous tag back in `.env` (see
  `.deploy-history`), then `scripts/deploy.sh up`.
- `SONARQUBE_VERSION` changed: stop sonarqube, restore the dump into an empty database, then run the
  previous version:

  ```bash
  docker compose stop sonarqube
  docker compose exec -T db dropdb -U sonar sonarqube
  docker compose exec -T db createdb -U sonar sonarqube
  docker compose exec -T db pg_restore -U sonar -d sonarqube --no-owner < backups/<file>.dump
  # put the previous SONARQUBE_VERSION back in .env
  scripts/deploy.sh up
  ```

  The Elasticsearch index in the `sonarqube-data` volume is rebuilt on start. The restore steps
  delete data: run them only after checking the dump file.

## Testing

Verified:

- 2026-12-04: `docker compose --env-file .env.example config --quiet`, `hadolint`, `shellcheck`:
  OK. `sonarqube/postgres:1.0.0` after build: 0 fixable HIGH/CRITICAL.
  `sonarqube:26.12.0.136340-community` with `.trivyignore.yaml`: exit 0.
- 2026-12-07: the same SonarQube image ran in a local CI sandbox (embedded database, not this
  Compose stack) and served real analyses from the GitLab pipeline; `compose config`, `hadolint`,
  `shellcheck` re-run after moving the files: all exit 0.

Not verified yet:

- This Compose stack has never been started (`up`); the `db` image running as uid 70 without gosu
  has not been started either.
- `scripts/deploy.sh check` has only completed the db part; the sonarqube part stopped when the disk
  filled up while downloading the Java DB.
