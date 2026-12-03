# Security Policy

## Supported versions

Only the **latest release** receives security fixes. Older versions are not supported.

| Version | Supported |
|---------|-----------|
| Latest release | ✅ |
| Older releases | ❌ |

---

## Reporting a vulnerability

**Please open a GitHub issue** with the prefix **`[SECURITY]`** in the title.

> There is no private email address for security reports. GitHub issues are the preferred channel. If the issue is especially sensitive, you may use [GitHub's private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing/privately-reporting-a-security-vulnerability) feature if enabled on this repository.

Include as much detail as you can:

- A clear description of the vulnerability
- Steps to reproduce or a proof-of-concept
- Potential impact
- Any suggested mitigations

---

## Scope

The following are **in scope**:

- The N-Studio Android app (source in `icon_formatter/lib/`, `icon_formatter/android/`)
- The bundled APK adaptive-icon template
- The Rust processing core (`icon_formatter/native/icon_core/`, `icon_formatter/rust/`)

The following are **out of scope**:

- Vulnerabilities in third-party dependencies (Flutter SDK, Rust crates, Gradle plugins, etc.) — please report those to the respective upstream projects
- Issues that require physical access to an already-unlocked device

---

## Response policy

This project is maintained on a best-effort basis. There is no guaranteed SLA or response time. We will acknowledge valid reports and aim to release a fix as quickly as possible.
