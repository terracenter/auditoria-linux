**[Español](README.md)** · English

# auditoria-linux

![License](https://img.shields.io/badge/license-GPL--3.0-blue)
![Status](https://img.shields.io/badge/status-Draft-orange)
![Stack](https://img.shields.io/badge/stack-Bash-informational)

**Read-only** audit scripts for Linux hosts (Ubuntu/Debian/RHEL family). They do not install packages, change configuration or touch the network. Use the piece that fits your case:

| Script | Purpose | Status |
|---|---|---|
| `auditar-host.sh` | **Launcher**: audits a remote host with one command (copies, runs with sudo, fetches and verifies the evidence package). Intended for level-1 support. | v0.15.0 `[DRAFT]` |
| `auditoria-root-acceso.sh` | Basic security menu: **who enabled root over SSH**, users with access, SSH, sudo/PAM, firewall, Fail2ban, Lynis, 30-day activity. CIS Level 2 criteria. | v0.15.0 `[DRAFT]` |
| `auditoria-host-linux.sh` | Full 7-phase audit (inventory, network, logs, backups…). | earlier |

![Audit flow with auditar-host.sh](docs/flujo-auditoria.svg)

Editable diagram source: [docs/flujo-auditoria.html](docs/flujo-auditoria.html). The diagram text is in Spanish.

## Status

- Version: see [VERSION](VERSION) and [CHANGELOG.md](CHANGELOG.md).
- Roadmap: [ROADMAP.md](ROADMAP.md).
- Principle: **auditing is reading, reporting and, at the end, recommending.** The scripts report facts (including who has access) and do not judge against policies written in the code. A responsibility notice is shown at start (`-y` accepts it).
- Not yet validated `[D]`: a full 9-step run with real root (including the 30-day activity report); see the Spanish README for the full list.
- Step-by-step usage, the manual procedure without the launcher and the audit phases are documented in the Spanish [README](README.md).

## Installation

Downloads the latest release package, verifies the **GPG signature** and the **SHA256**, and extracts it (no sudo, it does not touch your `~/.gnupg` keyring, nothing from the package is run). Requires `gpg` and `curl`.

```bash
curl -fsSL https://github.com/terracenter/auditoria-linux/releases/latest/download/install.sh | bash
```

Options: `-d DIR` (target, default `~/auditoria-linux`; must not exist or be empty), `-v TAG` (version), `--sin-firma` (skips the signature and checks only the SHA256; use it only if you cannot install `gpg`) and `-h` (help). E.g. `... | bash -s -- -d /opt/auditoria -v v0.15.0`.

The installer stops without extracting anything if any of these holds:

- The downloaded public key does not have exactly the fingerprint pinned inside `install.sh`.
- The signature of `SHA256SUMS` is invalid, was made by a key other than the pinned one, or by an expired or revoked key.
- The package SHA256 does not match `SHA256SUMS`.
- The package contains anything other than regular files and directories (links, devices, fifos).
- The package has unsafe paths (`../` or absolute).
- `gpg` is missing (without `--sin-firma`) or `SHA256SUMS` has no line for the package.

To review first, download `install.sh`, read it and run `bash install.sh`.

### Signing key fingerprint

| Item | Value |
|---|---|
| Fingerprint (40 hex) | **PENDING: published here and in `install.sh` once the key is generated** |
| Public key | `https://keys.openpgp.org/vks/v1/by-fingerprint/<FINGERPRINT>` |

Compare the fingerprint in this table with the one in `install.sh` and with the one published on `keys.openpgp.org`. While the cell says PENDING, `install.sh` refuses signed installs; there is no signed release yet.

### Manual verification (without the installer)

Download `auditoria-linux.tar.gz`, `SHA256SUMS` and `SHA256SUMS.asc` from the release, and the public key by fingerprint. Use a temporary keyring so yours stays untouched:

```bash
export GNUPGHOME="$(mktemp -d)"; chmod 700 "$GNUPGHOME"
curl -fsSL "https://keys.openpgp.org/vks/v1/by-fingerprint/<FINGERPRINT>" -o pub.asc
gpg --import pub.asc
gpg --fingerprint <FINGERPRINT>        # compare all 40 digits with the published ones
gpg --verify SHA256SUMS.asc SHA256SUMS # must say "Good signature", not "expired" or "revoked"
sha256sum -c SHA256SUMS                # must say "auditoria-linux.tar.gz: OK"
```

On a fresh keyring, `gpg` also prints `WARNING: This key is not certified with a trusted signature` and `[unknown]`. That is expected: trust comes from comparing the 40 fingerprint digits, not from the web of trust.

### Known limitations

- **No rollback protection.** Whoever can serve you an old release with its valid signature gets an old version installed. The installer keeps no minimum acceptable version. If you need a specific version, check it with `-v`.
- **The release workflow pins actions by tag, not by SHA**, and the `contents: write` permission is set at workflow level (there is a single job). Mitigations: the release is created as a draft with `--verify-tag`, and the signing key is never in CI: the maintainer signs `SHA256SUMS` by hand and uploads `SHA256SUMS.asc` before publishing.
- **Test environment variables.** `AUDITORIA_BASE_URL`, `AUDITORIA_PUBKEY_URL` and `AUDITORIA_GPG` allow a mirror or an alternative `gpg`; whoever controls your environment already controls execution. The trusted fingerprint cannot be replaced through the environment.
- **Not yet verified:** a real run of the workflow on GitHub Actions and an install against a real signed release. Tested only with `gpg` 2.4.7.

## Usage

```bash
./auditar-host.sh user@host
```

## Development

Tests need no network and no root:

```bash
./tests/test-lanzador.sh
./tests/test-usuarios.sh
./tests/test-agentes.sh
./tests/test-actividad.sh
./tests/test-aviso.sh
./tests/test-limpieza-host.sh
./tests/test-firewall-sin-abortar.sh
./tests/test-guardia-outdir.sh
./tests/test-marca-blanca.sh
```

## Documentation

- [README.md](README.md): main documentation (Spanish).
- [SECURITY.md](SECURITY.md): security policy.
- [CONTRIBUTING.md](CONTRIBUTING.md): contribution rules.
- [ROADMAP.md](ROADMAP.md): project status and direction.
- [CHANGELOG.md](CHANGELOG.md): change history.

## Security

Do not commit evidence packages (`auditoria-*.tar.gz`, `auditoria-*/`): they contain host configuration. Do not store secrets, tokens, `.env`, logs or local databases in the repository.

## License

GPL-3.0. See [LICENSE](LICENSE).

### Third-party licenses

`vendor/lynis/` is Lynis by CISOfy, licensed under GPLv3. It keeps its own license and copyright.
