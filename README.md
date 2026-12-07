# security-scanning

Shared CI templates that add security scanning to any application repository, with the same
blocking gates on **GitLab CI** and **GitHub Actions**:

- **SonarQube**: code quality, SAST, security hotspots, coverage; blocks when the quality gate fails.
- **Trivy**: secrets, dependency CVEs, IaC misconfigurations, container images; blocks on serious findings.

The SonarQube server these templates report to is in [`sonarqube-server/`](sonarqube-server/README.md).

```
.github/workflows/trivy.yml       reusable workflow: trivy:secrets|dependencies|iac|image
.github/workflows/sonarqube.yml   reusable workflow: sonarqube (waits for the quality gate)
.github/workflows/lint.yml        self-check of this repo (actionlint, yamllint) on push/PR
gitlab/trivy.gitlab-ci.yml        the same four Trivy jobs for GitLab
gitlab/sonarqube.gitlab-ci.yml    the sonarqube job for GitLab
examples/github-ci.yml            example .github/workflows/ci.yml for an application repo
examples/gitlab-ci.yml            example .gitlab-ci.yml for an application repo
.trivyignore.example.yaml         example exceptions file for an application repo
CODEOWNERS                        every change needs a DevSecOps review
sonarqube-server/                 the SonarQube + PostgreSQL Compose stack (own README)
```

## Gates

| Job | Scans | Blocks when | Reports |
|---|---|---|---|
| `trivy:secrets` | secrets in the working tree | any secret is found | JSON, SARIF (+ JUnit on GitLab) |
| `trivy:dependencies` | CVEs in lockfiles (pip, npm, go, maven, …) | HIGH/CRITICAL **with a fix available** | + CycloneDX SBOM |
| `trivy:iac` | Dockerfile, Compose, Kubernetes, Helm, Terraform | HIGH/CRITICAL misconfiguration | JSON, SARIF |
| `trivy:image` | the pushed image | HIGH/CRITICAL with a fix available, secrets in layers | + SBOM |
| `sonarqube` | bugs, code smells, vulnerabilities, hotspots, coverage | quality gate fails | in SonarQube, with Trivy SARIF as external issues |

**Deploy runs only when every gate passes.** The `deploy` job in `examples/` lists the build, all
four Trivy jobs and `sonarqube` in `needs`: an image with a fixable HIGH/CRITICAL CVE makes
`trivy:image` exit 1, `deploy` is skipped and the running release stays in place. Deploy uses the
exact image that was scanned (tag `$CI_COMMIT_SHA` / `github.sha`), on the default branch only,
through a `production` environment (GitHub: required reviewers; GitLab: protected environment).

`sonarqube` still runs when a Trivy gate fails, so both reports exist. It runs on the default branch
only because **SonarQube Community Build does not analyse branches or merge/pull requests**; with
Developer Edition or higher set GitLab `SONAR_MR_ANALYSIS: "true"` or GitHub `pr-analysis: true`.

Pinned versions: `aquasec/trivy:0.76.2` (chosen over 0.77.0, released 2026-12-01, to leave the
community time to catch a broken or malicious release, as happened when trivy 0.69.4 was pulled in
March 2026), `sonarsource/sonar-scanner-cli:12.5.0.4351_8.5.0` (GitLab, linux/amd64 only),
`SonarSource/sonarqube-scan-action` v8.5.1 (GitHub, scanner 8.5.0.16571).

## SonarQube token

In SonarQube, create a technical user `ci-scanner` with only *Execute Analysis* + *Create Projects*
(not an admin, local login), then **log in as that user** to create a **Global Analysis Token**
(`sqa_…`) with an expiry date: an admin cannot generate this token type for another user.
This token type can only submit analyses; it cannot call other APIs. For sensitive repositories use
a dedicated Project Analysis Token (`sqp_…`). Projects are created automatically on first analysis.

## GitLab CI

1. Push this repository to GitLab, e.g. `<group>/security-scanning`, tag `v1.0.0`, and protect
   `v*` tags (*Settings → Repository → Protected tags*).
2. At **group** level (*Settings → CI/CD → Variables*):

   | Variable | Value | Flags |
   |---|---|---|
   | `SONAR_HOST_URL` | `https://sonarqube.<domain>` | |
   | `SONAR_TOKEN` | Global Analysis Token | Masked + Hidden + Protected |

   Protected: only pipelines of protected branches/tags can read it, which matches the job running
   on the default branch only.
3. In the application repository: copy `examples/gitlab-ci.yml` to `.gitlab-ci.yml`, adjust the
   `include` (`project`, `ref`) and the build job. Repositories without an image: drop
   `TRIVY_SCAN_IMAGE` and the build job.

Tunables: `TRIVY_GATE_SEVERITY`, `TRIVY_VERSION`, `SONAR_SCANNER_IMAGE`, `SONAR_PROJECT_KEY`; for
other environments see *Running anywhere*. JUnit reports show in the **Tests** tab; the
`container_scanning` merge request widget needs GitLab Ultimate.

## GitHub Actions

1. Repository: [`phuocnguyennb19-ui/security-scanning`](https://github.com/phuocnguyennb19-ui/security-scanning);
   tag `v1.0.0`. Add a ruleset that protects `v*` tags (no deletion or update): every caller of
   `@v1.0.0` then runs exactly that code; for stricter pinning call a commit SHA. Private/internal
   repository: allow other repositories to use its workflows in *Settings → Actions → General → Access*.
2. At **organization** level (*Settings → Secrets and variables → Actions*), limited to *Selected
   repositories*: `SONAR_HOST_URL`, `SONAR_TOKEN`. Pull requests from forks get no secrets, so they
   are not analysed.
3. In the application repository: copy `examples/github-ci.yml` to `.github/workflows/ci.yml` and
   adjust the build job. Without GitHub Advanced Security (private repositories): delete the
   `code-scanning` job.

`trivy.yml` inputs: `image`, `gate-severity`, `trivy-version`, `runs-on` (the runner needs Docker);
inputs for other environments: see *Running anywhere*.
`sonarqube.yml` inputs: `project-key` (default `<owner>_<repo>`), `pr-analysis`, `trivy-reports`,
`runs-on`.

Hardening: Trivy runs as `docker run aquasec/trivy:<version>` (no third-party action); every action
is pinned by commit SHA; `permissions: {}` at workflow level and each job asks only for what it
uses; checkout with `persist-credentials: false`; inputs reach scripts through `env`, never through
`${{ }}` inside `run`. Reports are uploaded as `trivy-<scan>` artifacts, kept for 30 days.

## Running anywhere

The templates assume no particular GitLab/GitHub instance, registry or runner architecture. They work
out of the box on gitlab.com / GitHub.com with amd64 or arm64 runners; everything else is a variable:

| Situation | GitLab (CI/CD variables) | GitHub (`with:` / `secrets:` of `trivy.yml`) |
|---|---|---|
| Self-managed GitLab / GHES | `include: project:` works on any instance; another instance: mirror this repo | GHES: the pinned actions must be available (GitHub Connect or a mirror) |
| arm64 runners / non-amd64 images | detected from the runner architecture; built elsewhere: `TRIVY_PLATFORM: linux/arm64` | detected; built elsewhere: `platform: linux/arm64` |
| No Internet access / Docker Hub limits | `TRIVY_IMAGE_REPOSITORY`, `SONAR_SCANNER_IMAGE`, `TRIVY_DB_REPOSITORY`, `TRIVY_JAVA_DB_REPOSITORY` | `trivy-repository`, `db-repository`, `java-db-repository` |
| Private registry (Harbor, ECR, Nexus, …) | `TRIVY_USERNAME` / `TRIVY_PASSWORD` (masked); the job token only goes to `$CI_REGISTRY` | secrets `registry-username` / `registry-password`; `GITHUB_TOKEN` only goes to `ghcr.io` |
| Plain-HTTP registry / self-signed certificate | `TRIVY_INSECURE: "true"` | `insecure-registry: true` |
| Runners need tags / runner selection | `default: tags: [...]` in the including file (applies to the template jobs too) or override per job | `runs-on` |
| arm64-only runner fleet | `sonarqube` needs an amd64 runner (the scanner image is amd64 only) or qemu binfmt | nothing: the action downloads the scanner for the runner architecture |

Minimum requirements: GitLab docker or kubernetes executor and a `test` stage; GitHub Linux runners
with Docker (`ubuntu-*` have it).

## Per-repository configuration

`sonar-project.properties` at the repository root (without it, the default key is used):

```properties
sonar.projectKey=group_app
sonar.sources=src
sonar.tests=tests
sonar.exclusions=**/migrations/**,**/vendor/**
sonar.python.coverage.reportPaths=coverage.xml
```

Coverage: have a test job export `coverage.xml` as an artifact; on GitLab override `needs` of
`sonarqube` (keep the three Trivy jobs `optional: true` and add the test job). Java needs
`sonar.java.binaries`: use the Maven/Gradle Sonar plugin in a job of your own.

## Exceptions (false positives / accepted risk)

Never lower the gate, never add `allow_failure` / `continue-on-error`. Copy
`.trivyignore.example.yaml` to `.trivyignore.yaml` at the application repository root. Every entry
is scoped to an exact package/path, with a reason, an owner and an `expired_at` date; once expired
the entry stops matching and the pipeline blocks again. DevSecOps approves exceptions in the MR/PR,
not only the requester.

## Protecting application repositories

Anyone who can change `.gitlab-ci.yml` / `.github/workflows/` on a protected branch can read
`SONAR_TOKEN` (masking only hides it in logs). Protect the default branch (MR/PR + review required)
and add CODEOWNERS for those files.

## Releases

Change on a branch → MR/PR (CODEOWNERS review, `lint.yml` green) → merge → new tag (`v1.1.0`).
Tags version the CI templates; a change under `sonarqube-server/` alone needs no new tag.
Never move an existing tag. Application repositories bump their `ref` / `@tag` when ready;
rollback = go back to the previous tag.

## Testing

Verified:

- Lint: `actionlint 1.7.12` (including shellcheck of every `run`) and `yamllint` on the workflows,
  templates and examples: clean. Action SHAs resolved with `git ls-remote` from the tag in the comment.
- Job scripts against fixture repositories with deliberate issues, in `aquasec/trivy:0.76.2`
  (GitLab) and with Docker on the host (GitHub): `secrets`, `dependencies` (CVE-2018-18074) and
  `iac` (DS-0002) exit 1 with all JSON/JUnit/SARIF/SBOM reports, secrets masked; clean fixtures and
  unexpired exceptions exit 0; expired exceptions exit 1.
- Registry credentials: GitLab sends the job token only to `$CI_REGISTRY`, GitHub sends
  `GITHUB_TOKEN` only to `ghcr.io`; a Docker Hub image gets no credentials (both platforms).
- **End-to-end GitLab flow in a local sandbox** (GitLab CE 19.5.9, Runner 19.5.5 docker executor on
  arm64, registry 3.1.3, SonarQube 26.12.0.136340, Docker 29.10.1 deploy target): this repository
  was pushed and tagged `v1.0.0`, a sample application included it, `SONAR_TOKEN` was a Masked +
  Hidden + Protected group variable, and every push to `main` triggered the pipeline:
  - clean commit: build, four Trivy jobs and `sonarqube` (Sonar way gate, project auto-created,
    SARIF imported) succeeded → `deploy` ran, the container became healthy and answered;
  - unpatched base image: `trivy:image` exited 1 on 12 fixable HIGH CVEs (busybox, OpenSSL,
    msgpack, urllib3, setuptools) → `deploy` **skipped**, the previous release kept running;
  - `SONAR_TOKEN` appeared in no job log.
- Found and fixed during that run: images that are not `linux/amd64` need a platform, otherwise
  `trivy:image` fails with a scan error that looks like a blocked image. The platform now defaults
  to the runner architecture; with a temporary plain-HTTP registry both platforms detected
  `linux/arm64`, passed the patched image, blocked the unpatched one, and honoured an explicit
  `linux/amd64` override.

Not verified yet:

- The end-to-end GitLab flow after adding platform detection, and a fix commit after a blocked one.
- Pulling Trivy from a mirror (`TRIVY_IMAGE_REPOSITORY` / `trivy-repository`): only shown that the
  value is used.
- GitHub Actions on GitHub itself (`workflow_call`, permissions, artifacts across workflows, SARIF
  upload, GHCR login); `sonarqube-scan-action` has not run yet.
- The `secrets` gate with a real-looking secret on either platform.
- Developer Edition (`SONAR_MR_ANALYSIS`, `pr-analysis`).
