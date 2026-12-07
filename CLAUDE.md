# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Two independent parts, each with its own Vietnamese `README.md`:

- `security-scanning/`: CI templates that application repos include to run SonarQube and Trivy
  (secrets, dependencies, IaC, image). GitLab in `gitlab/*.gitlab-ci.yml`, GitHub Actions reusable
  workflows in `.github/workflows/` (same gates: keep the two in step), callers in `examples/`.
  Meant to be pushed as its own repo `security-scanning`; `.github/workflows/lint.yml` is its self-check.
- `sonarqube-server/`: SonarQube Community Build + PostgreSQL Compose stack for one Linux VM, behind
  the OpenResty gateway (`../openresty`). Everything in it is relative to that folder.

No `.git` of its own: untracked inside the outer `~/Dylan` repo, so copy files aside before large
edits (last full copy: `../Sonarqueue.bak-20261207`). Don't commit or push from `~/Dylan`.
`sonarqube-server/.env` and `sonarqube-server/backups/` hold private material: don't read them.

## Commands

```bash
cd sonarqube-server
docker compose --env-file .env.example config --quiet    # render (.env vars use :?)
hadolint image/postgres.dockerfile && shellcheck scripts/deploy.sh
scripts/deploy.sh check|build|backup|up|status           # needs .env; up starts the real stack: ask first
```

GitHub workflows: `rhysd/actionlint:1.7.12` in Docker (bundles shellcheck; needs a git repo around the
files, so copy them into a scratch repo, as `lint.yml` does). No local runner for either platform:
test a job by extracting its script (`ruby -ryaml`) and running it with `sh` against a fixture
directory, inside `aquasec/trivy:<TRIVY_VERSION>` for GitLab jobs, or on the host with Docker for
the GitHub `Scan and gate` steps.

## Design rules

- Images pinned by version only, no `@sha256`. Fix CVEs in the image (`apk upgrade`, drop unused
  binaries) and gate with `trivy image --severity HIGH,CRITICAL --ignore-unfixed`.
- GitHub actions pinned by commit SHA with the tag in a comment (resolve with `git ls-remote`, peel
  annotated tags with `^{}`). Trivy runs via `docker run`, not a third-party action.
  `permissions: {}` at workflow level, per-job minimum; inputs reach `run` via `env` only.
- Registry credentials for image scans go only to the matching registry (GHCR for `GITHUB_TOKEN`,
  `$CI_REGISTRY` for the GitLab job token); anything else needs explicit credentials.
- `.trivyignore.yaml` entries: exact `purls`/`paths`, a statement with evidence, `expired_at`.
  Never lower the gate severity, add `allow_failure`/`continue-on-error`, or a disable switch.
- Trivy aborts if `TRIVY_IGNOREFILE` names a missing file: export it only when the file exists.
  `trivy convert` has no `--ignore-unfixed`, so CVE gates are a second scan pass with
  `--skip-db-update`; secret and IaC gates use `trivy convert --exit-code 1`.
- `sonarqube` job: default branch only (Community Build has no branch/MR analysis), still runs after
  a Trivy gate failure, imports `trivy-*.sarif` as external issues.
- `SONARQUBE_VERSION` upgrades migrate the DB one way: rollback is a `pg_restore` of the backup
  taken before the upgrade, not a tag change.
