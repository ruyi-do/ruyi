# Security Policy

Please do not report security vulnerabilities in public GitHub issues.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: open the **Security** tab of this repository and select **Report a vulnerability**. Include:

- Affected version (see root `VERSION`) and platform
- Minimal steps to reproduce
- Impact assessment (e.g., sandbox escape, capability token bypass, credential exposure)

## Security boundaries

For details on local storage paths, credential permissions (`~/.ruyi/auth.json`, mode `0600`), Seatbelt/`bwrap` sandboxing, and hard policy denials, see [docs/privacy.zh.md](docs/privacy.zh.md) and [docs/user/features/approvals-sandbox.zh.md](docs/user/features/approvals-sandbox.zh.md).

Security fixes ship in the latest release.
