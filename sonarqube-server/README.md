# sonarqube-server

SonarQube Community Build + PostgreSQL bằng Docker Compose trên 1 Linux VM, sau gateway OpenResty
(`../../openresty`). Template CI để quét code nằm ở `security-scanning`.

```
compose.yml               sonarqube (Community Build) + db (PostgreSQL 17)
image/postgres.dockerfile postgres:17.12-alpine3.24 + apk upgrade, bỏ gosu, chạy uid 70
.env.example              biến của stack (copy sang .env, chmod 600)
.trivyignore.yaml         ngoại lệ CVE cho image của stack (có hạn expired_at)
scripts/deploy.sh         check | build | backup | up | status
```

`.env`, `backups/` và `.deploy-history` không đưa vào git (`.gitignore`).

## Phiên bản (kiểm tra 2026-12-04)

| Thành phần | Image | Ghi chú |
|---|---|---|
| SonarQube | `sonarqube:26.12.0.136340-community` | Ubuntu 24.04, 0 CVE OS HIGH/CRITICAL có bản vá; 2 jar vendor, xem Ngoại lệ |
| PostgreSQL | `sonarqube/postgres:<SONAR_STACK_TAG>` từ `postgres:17.12-alpine3.24` | upstream: 14 HIGH Alpine + 26 trong gosu → sau build: 0 |

Ghim theo version, không dùng digest. Nâng version: đổi tag trong `.env`, `scripts/deploy.sh build`
(có gate Trivy).

## Dựng server

Yêu cầu trên VM (Elasticsearch trong SonarQube không khởi động nếu thiếu):

```bash
sudo sysctl -w vm.max_map_count=524288 fs.file-max=131072
printf 'vm.max_map_count=524288\nfs.file-max=131072\n' | sudo tee /etc/sysctl.d/99-sonarqube.conf
```

RAM: ~4 GB cho sonarqube + 1 GB cho db. Stack OpenResty phải chạy trước (tạo network `gateway`).
`scripts/deploy.sh check` cần `docker`, `hadolint`, `trivy` trên VM.

```bash
cp .env.example .env && chmod 600 .env    # điền SONAR_DB_PASSWORD, SONAR_PUBLIC_URL
scripts/deploy.sh build                   # build db, pull sonarqube, gate Trivy
scripts/deploy.sh up                      # up -d --wait (lần đầu ~3-5 phút)
scripts/deploy.sh status
```

OpenResty proxy `https://sonarqube.<domain>` → `http://sonarqube:9000` (cùng network `gateway`).
UI cũng mở ở `127.0.0.1:9000` trên VM (SSH tunnel khi cần).

## Cấu hình lần đầu (UI)

1. Đăng nhập `admin` / `admin`, đổi mật khẩu ngay.
2. *Administration → Security*: bật **Force user authentication**; đặt *Maximum allowed lifetime
   of tokens* (ví dụ 90 ngày); tích hợp GitLab/GitHub OAuth hoặc SAML cho người dùng nếu có.
3. *Quality Gates*: dùng **Sonar way** (chặn khi code mới có bug/vuln/hotspot chưa review,
   coverage < 80%, duplication > 3%) hoặc copy ra gate riêng nếu cần nới coverage giai đoạn đầu.
4. Tạo user kỹ thuật `ci-scanner` (local, không admin), cấp *Execute Analysis* + *Create Projects*.
   **Đăng nhập bằng chính `ci-scanner`** (*My Account → Security*) để tạo **Global Analysis Token**
   có hạn: SonarQube từ chối admin tạo loại token này cho user khác ("A Global Analysis Token cannot
   be generated for another user", đã thử 2026-12-07 trên 26.12.0.136340). Cách đưa token vào GitLab/GitHub: README của
   `security-scanning`.

Khuyến nghị ở OpenResty: chỉ cho IP của runner gọi `/api/ce/submit` (endpoint nhận kết quả quét),
để token có lộ cũng không dùng được từ nơi khác. Community Build không có audit log: log truy cập
của gateway là nguồn điều tra chính.

## Ngoại lệ CVE của stack

`.trivyignore.yaml` (hết hạn 2027-03-04), dùng bởi `scripts/deploy.sh check`:

| CVE | Thành phần | Lý do |
|---|---|---|
| CVE-2026-102554 (HIGH) | guava 32.0.1 trong module x-pack-security của Elasticsearch nhúng | vendor bundle, chưa có image community bản vá; ES chỉ nghe loopback |
| CVE-2024-41909 (HIGH) | mina-sshd shade trong `sonar-scanner-engine` | server chỉ phục vụ file cho scanner tải về, không chạy trong container |

Đây là rủi ro được chấp nhận, không phải false positive: kiểm tra lại mỗi lần nâng `SONARQUBE_VERSION`.

## Nâng cấp và rollback

Nâng `SONARQUBE_VERSION` sẽ **migrate DB một chiều**: không quay về version cũ chỉ bằng đổi tag.

```bash
scripts/deploy.sh backup          # backups/sonarqube-<time>-<version>.dump (chmod 600)
# sửa SONARQUBE_VERSION (và/hoặc SONAR_STACK_TAG) trong .env
scripts/deploy.sh build && scripts/deploy.sh up
```

Rollback:

- Chỉ đổi `SONAR_STACK_TAG` (image db): đặt lại tag cũ trong `.env` (xem `.deploy-history`),
  `scripts/deploy.sh up`.
- Đã đổi `SONARQUBE_VERSION`: dừng sonarqube, khôi phục dump vào DB rỗng, rồi chạy version cũ:

  ```bash
  docker compose stop sonarqube
  docker compose exec -T db dropdb -U sonar sonarqube
  docker compose exec -T db createdb -U sonar sonarqube
  docker compose exec -T db pg_restore -U sonar -d sonarqube --no-owner < backups/<file>.dump
  # đặt lại SONARQUBE_VERSION cũ trong .env
  scripts/deploy.sh up
  ```

  Index Elasticsearch trong volume `sonarqube-data` được dựng lại khi khởi động. Các bước restore
  là thao tác xoá dữ liệu: chỉ chạy khi đã kiểm tra file dump.

## Đã kiểm chứng / chưa kiểm chứng

Đã chạy:

- 2026-12-04: `docker compose --env-file .env.example config --quiet`: OK; `hadolint`,
  `shellcheck`: OK. `sonarqube/postgres:1.0.0` sau build: 0 HIGH/CRITICAL có bản vá.
  `sonarqube:26.12.0.136340-community` với `.trivyignore.yaml`: exit 0.
- 2026-12-07, sau khi chuyển vào thư mục này: `compose config --quiet`, `hadolint`, `shellcheck`:
  cả ba exit 0.

Chưa kiểm chứng:

- Stack chưa `up` lần nào (SonarQube chưa khởi động); `db` chạy uid 70 không có gosu chưa thử.
- `scripts/deploy.sh check` mới chạy hết phần db; phần sonarqube dừng vì đĩa đầy khi tải Java DB.
