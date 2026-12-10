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

Downloads the latest release package, verifies its SHA256 and extracts it (no sudo, nothing from the package is run):

```bash
curl -fsSL https://github.com/terracenter/auditoria-linux/releases/latest/download/install.sh | bash
```

Options: `-d DIR` (target, default `~/auditoria-linux`) and `-v TAG` (version), e.g. `... | bash -s -- -d /opt/auditoria -v v0.15.0`. If the SHA256 does not match, nothing is extracted. To review first, download `install.sh`, read it and run `bash install.sh`.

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
