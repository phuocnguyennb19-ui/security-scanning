# SonarQube + Trivy

Hai phần độc lập, mỗi phần có README riêng:

| Thư mục | Nội dung | Đích |
|---|---|---|
| [`security-scanning/`](security-scanning/README.md) | Template CI quét bảo mật (SonarQube + Trivy) cho GitLab CI và GitHub Actions | push thành repo `security-scanning` trên GitLab/GitHub |
| [`sonarqube-server/`](sonarqube-server/README.md) | Server SonarQube Community Build + PostgreSQL (Docker Compose, 1 VM, sau OpenResty) | VM vận hành |
# security-scanning
