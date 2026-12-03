# Security Policy

Please do not open a public issue for a vulnerability that could expose tokens,
session data, or remote command execution.

Use GitHub's private security advisory feature for this repository, or contact
the maintainer through the repository profile. Include reproduction steps and
the affected component (macOS panel, Android app, or bridge).

The bridge is a privileged service: it can run Claude Code commands in a VM.
Use TLS, a strong token, and a trusted network. Never commit generated
certificates, private keys, `.venv`, `local.properties`, or build artifacts.
