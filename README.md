# auditoria-linux

![Licencia](https://img.shields.io/badge/licencia-GPL--3.0-blue)
![Estado](https://img.shields.io/badge/estado-Borrador-orange)
![Stack](https://img.shields.io/badge/stack-Bash-informational)

Scripts de auditoría **read-only** para hosts Linux (Ubuntu/Debian/RHEL family).
Principio: **auditar es leer, reportar y, al final, recomendar.** Los scripts no juzgan contra políticas escritas en el código: reportan hechos y recomiendan.
Hay tres piezas; usa la que corresponda:

| Script | Para qué | Estado |
|---|---|---|
| `auditar-host.sh` | **Lanzador**: audita un host remoto con un solo comando (copia, ejecuta con sudo, trae y verifica el paquete). Pensado para soporte nivel 1. | v0.15.0 `[BORRADOR]` |
| `auditoria-root-acceso.sh` | Seguridad básica con menú: **quién habilitó root por SSH**, usuarios con acceso, SSH, sudo/PAM, firewall, Fail2ban, Lynis y actividad de 30 días. Criterio CIS Level 2. | v0.15.0 `[BORRADOR]` |
| `auditoria-host-linux.sh` | Auditoría completa de 7 fases (inventario, red, logs, backups…) más una fase 0 de comprobaciones previas. | previo |

El roadmap está en [ROADMAP.md](ROADMAP.md).

![Flujo de una auditoría con auditar-host.sh](docs/flujo-auditoria.svg)

Fuente editable del diagrama: [docs/flujo-auditoria.html](docs/flujo-auditoria.html). Estándares del repositorio: [presentación en GitHub](docs/github-repository-standard.md), [aprobación de PRs](docs/politica-aprobacion-pr.md) y [protección de ramas](docs/politica-branch-protection.md).

## Instalación

Descarga el paquete de la última release, verifica la **firma GPG** y el **SHA256**, y lo extrae (no usa sudo, no toca su llavero `~/.gnupg` y no ejecuta nada del paquete). Necesita `gpg` y `curl`.

```bash
curl -fsSL https://github.com/terracenter/auditoria-linux/releases/latest/download/install.sh | bash
```

Opciones: `-d DIR` (destino, por defecto `~/auditoria-linux`; debe no existir o estar vacío), `-v TAG` (versión), `--sin-firma` (omite la firma y verifica solo el SHA256; úselo únicamente si no puede instalar `gpg`) y `-h` (ayuda). Por ejemplo: `... | bash -s -- -d /opt/auditoria -v v0.15.0`.

El instalador se detiene sin extraer nada si ocurre cualquiera de estas condiciones:

- La llave pública descargada no tiene exactamente el fingerprint fijado dentro de `install.sh`.
- La firma de `SHA256SUMS` es inválida, fue hecha por otra llave que no es la fijada, o por una llave expirada o revocada.
- El SHA256 del paquete no coincide con `SHA256SUMS`.
- El paquete trae algo que no sea un archivo o una carpeta (enlaces, dispositivos, fifos).
- El paquete trae rutas inseguras (con `../` o absolutas).
- Falta `gpg` (sin `--sin-firma`) o `SHA256SUMS` no tiene la línea del paquete.

Si prefiere revisar antes de ejecutar, descargue `install.sh`, léalo y corra `bash install.sh`.

### Fingerprint de la llave de firma

| Dato | Valor |
|---|---|
| Fingerprint (40 hex) | **PENDIENTE: se publica aquí y en `install.sh` al generar la llave** |
| Llave pública | `https://keys.openpgp.org/vks/v1/by-fingerprint/<FINGERPRINT>` |

Compare el fingerprint de esta tabla con el que aparece en `install.sh` y con el publicado en `keys.openpgp.org`. Mientras la celda diga PENDIENTE, `install.sh` rechaza la instalación con firma; no hay release firmada todavía.

### Verificación manual (sin el instalador)

Descargue de la release `auditoria-linux.tar.gz`, `SHA256SUMS` y `SHA256SUMS.asc`, y la llave pública por su fingerprint. Use un llavero temporal para no tocar el suyo:

```bash
export GNUPGHOME="$(mktemp -d)"; chmod 700 "$GNUPGHOME"
curl -fsSL "https://keys.openpgp.org/vks/v1/by-fingerprint/<FINGERPRINT>" -o pub.asc
gpg --import pub.asc
gpg --fingerprint <FINGERPRINT>        # compare las 40 cifras con las publicadas
gpg --verify SHA256SUMS.asc SHA256SUMS # debe decir "Good signature" y no "expired" ni "revoked"
sha256sum -c SHA256SUMS                # debe decir "auditoria-linux.tar.gz: OK"
```

En un llavero nuevo, `gpg` también muestra `WARNING: This key is not certified with a trusted signature` y `[unknown]`. Es lo esperado: la confianza viene de comparar las 40 cifras del fingerprint, no de la web of trust.

### Limitaciones conocidas

- **Sin protección contra rollback.** Quien pueda servirle una release antigua, con su firma válida, logra que se instale una versión vieja. El instalador no lleva un registro de la versión mínima aceptable. Si instala una versión concreta, compruebe con `-v` que es la que espera.
- **Las acciones del flujo de release están fijadas por etiqueta, no por SHA**, y el permiso `contents: write` está a nivel del workflow (hay un solo job). Mitigaciones: la release se crea como borrador, con `--verify-tag`, y la llave de firma nunca está en el CI: el mantenedor firma `SHA256SUMS` a mano y sube `SHA256SUMS.asc` antes de publicar.
- **Variables de entorno de prueba.** `AUDITORIA_BASE_URL`, `AUDITORIA_PUBKEY_URL` y `AUDITORIA_GPG` permiten usar un espejo o un `gpg` alternativo; quien controla su entorno ya controla la ejecución. El fingerprint de confianza no se puede sustituir por entorno.
- **No verificado todavía:** la ejecución real del flujo en GitHub Actions y la instalación contra una release real firmada. Probado solo con `gpg` 2.4.7.

## Aviso de responsabilidad

Al iniciar, los scripts muestran un aviso de responsabilidad y piden escribir `si`. Con `-y` (o `--yes`) el aviso se muestra igual y se entiende aceptado. El aviso también va en la primera página del informe. La auditoría puede encontrar información delicada (claves en comandos, usuarios, llaves, registros de actividad): úsela solo en hosts que esté autorizado a auditar.

## auditoria-root-acceso.sh

Solo lectura: no instala paquetes, no cambia configuración, no toca la red.
Excepciones declaradas: Lynis escribe `/var/run/lynis.pid` y temporales en `/tmp`
(se borran al terminar), y `sudo -l -U root` (solo con FreeIPA/sssd) deja una
entrada en el log de sudo.

### Pasos del menú

| # | Paso | Qué revisa |
|---|---|---|
| 1 | Preflight | SO, red, FreeIPA/sssd, **agente de monitoreo (Zabbix) y cliente de inventario (GLPI)** (se reporta si están instalados o activos), servicios en escucha, herramientas |
| 2 | Acceso a root | `sshd -T` efectivo (Match, drop-ins), authorized_keys, UID 0, línea de tiempo de archivos, logs/auditd: **quién lo habilitó** y **usuarios con acceso** (se reportan como hechos, con su origen; BANDERA ROJA solo si root está activo) |
| 3 | SSH | 25 reglas CIS L2 sobre la configuración efectiva |
| 4 | sudo / PAM / su | sudoers, `pam_wheel`, faillock, pwquality, permisos de `/etc/shadow` |
| 5 | Firewall | nftables / ufw / firewalld / iptables |
| 6 | Fail2ban | una jaula por servicio protegible, `ignoreip`, `recidive` |
| 7 | Lynis | Lynis 3.1.7 vendorizado, verificado por SHA256 + firma GPG |
| 8 | Actividad de 30 días | tabla `fecha – usuario – comando – resumen` con la mejor fuente disponible (auditd > registro de sudo > logins > `.bash_history`); claves encontradas en comandos |
| 9 | Empaquetar | `.tar.gz` + `.sha256` + `MANIFEST.txt` |

Opciones: `--all` (ejecuta los 9 pasos sin menú), `-y` / `--yes` (acepta el aviso de responsabilidad), `-o DIR` (directorio de salida;
por defecto el directorio actual), `-h`.

### Paso 8: actividad de 30 días

Deja dos archivos en la evidencia: `08-actividad-30-dias.md` (legible; las advertencias y las claves van arriba) y `08-actividad-30-dias.tsv`
(columnas `fecha-hora`, `usuario`, `comando`, `resumen`, `fuente`, `verificable`). Ambos tienen las mismas filas.

- **Cada fila lleva fecha y hora completas.** Sin timestamp no entra como evidencia.
- Las filas de auditd, sudo y logins son **verificables** (las escribe el sistema). El `.bash_history` con fecha entra marcado **no verificable** (el usuario puede editarlo).
- El `.bash_history` sin fecha no entra a la tabla: se reporta como «no auditable» y se recomienda activar auditd.
- La columna `resumen` sale de un diccionario interno de comandos estándar; un comando fuera del diccionario figura como «Comando no reconocido».
- Si no hay ningún registro, se dice; no se inventa.
- **Claves en comandos**: salen en claro, en una sección al inicio del informe y en pantalla al terminar, con el texto «Clave encontrada en un comando. Verifique si sigue vigente y cámbiela.» El script no prueba las claves; probarlas corresponde a quien audita.

### Procedimiento para iniciar una auditoría (soporte nivel 1)

Necesitas: acceso SSH al host con un usuario con `sudo` (te pedirá su contraseña) y el repo en tu equipo.

```bash
git pull                                 # dentro de la carpeta del repo
./auditar-host.sh usuario@host           # o usuario@IP
```

El lanzador corre en **tu equipo** y hace todo: copia el script y `vendor/` al host, ejecuta la auditoría
con `sudo` (los 9 pasos), trae el `.tar.gz`, verifica el SHA256, comprueba que no falte ningún paso y
termina con `=== RESULTADO: OK ===` o `=== RESULTADO: FALLO ===`. Te pide la contraseña de SSH una sola vez
y la de `sudo` de tu usuario; no guarda contraseñas ni llaves. En el host, la auditoría muestra el aviso de responsabilidad y pide escribir `si`. Opciones: `-d DIR` (carpeta local donde dejar el paquete; por defecto, `auditorias/` junto al lanzador, que se crea sola con permisos 700) y
`-e usuario@servidor:ruta` (envía el paquete por `scp` y verifica allí el SHA256). Si no das `-e`, al terminar te pregunta a dónde enviarlo; Enter = no enviar.

- **`RESULTADO: OK`**: el paquete está verificado en tu equipo (y en el destino de `-e`, si lo diste). El lanzador
  **borra solo del host** lo que él copió y generó en `~/auditoria/`; no pregunta si borrar (sí pregunta a dónde enviar el paquete). Entrega el `.tar.gz` que indica
  la última línea a quien va a analizarlo.
- **`RESULTADO: FALLO`**: no entregues el paquete; en el host no se borra nada. Guarda la salida completa y avisa.
- **`ATENCIÓN: N BANDERA(S) ROJA(S)`**: root está activo (SSH, contraseña o llaves). No es un fallo de la auditoría: revise el informe y no toque nada en el host. Los usuarios con acceso se listan como hechos; decidir si son correctos le corresponde a quien lee el informe.
- El script de auditoría imprime al final «Para copiarlo: sudo chown…»: **ignóralo**, el lanzador ya lo hace.

Reglas para soporte N1:
- **No corrijas nada** en el host aunque el script marque FAIL. Las correcciones las aprueba el responsable del host.
- Si el host no tiene `gpg`, Lynis no se ejecuta (es intencional); anótalo y continúa con el resto.
- Si el script falla o da un error que no entiendes, guarda el mensaje completo y avisa; no lo modifiques.
- El paquete contiene configuración del host: trátalo como confidencial.

### Alternativa manual (sin el lanzador)

Mismo resultado en pasos sueltos. Solo si el lanzador no sirve en tu entorno.

1. **En tu equipo**, actualiza el repo: `git pull` dentro de la carpeta del repo.
2. **Copia al host** el script **y** la carpeta `vendor/` (sin `vendor/lynis/` el paso 7 falla):

   ```bash
   ssh usuario@host 'mkdir -p ~/auditoria'
   scp -r auditoria-root-acceso.sh vendor usuario@host:~/auditoria/
   ```

   Estructura esperada en el host: `~/auditoria/auditoria-root-acceso.sh` y `~/auditoria/vendor/lynis/`.
3. **Entra al host y ejecuta** desde esa carpeta (la evidencia se guarda en el directorio actual):

   ```bash
   ssh usuario@host
   cd ~/auditoria
   sudo ./auditoria-root-acceso.sh
   ```

   Lee el aviso de responsabilidad y escribe `si` (o usa `-y`). Elige `a` (todos los pasos en orden). Al final aparecen `auditoria-root-<host>-<fecha>.tar.gz` y su `.sha256`.
4. **Revisa el resultado**: si aparece `AVISO: pasos sin ejecutar`, repite el paso que falló. No sigas sin los 9 pasos.
5. **Hazte dueño del paquete** (lo crea root con permisos 600):

   ```bash
   sudo chown "$USER" auditoria-root-*.tar.gz auditoria-root-*.sha256
   ```
6. **Bájalo a tu equipo** y verifica la integridad:

   ```bash
   scp usuario@host:~/auditoria/auditoria-root-*.tar.gz* .
   sha256sum -c auditoria-root-*.sha256
   ```
7. **Entrégalo** a quien lo va a analizar (ver «Cómo trabajar los resultados»).
8. **Limpia el host**: borra `~/auditoria/` solo cuando el destinatario confirme que recibió el paquete.

### Tests

Sin red ni host real (usan `ssh`, `scp`, `sudo`, `id` y otros comandos falsos, con datos ficticios):

```bash
./tests/test-lanzador.sh              # 39 pruebas del lanzador
./tests/test-usuarios.sh              # 32 pruebas del reporte de usuarios con acceso
./tests/test-agentes.sh               # 14 pruebas de la detección de Zabbix/GLPI (corre una auditoría completa; tarda)
./tests/test-actividad.sh             # 23 pruebas del paso 8 (actividad de 30 días)
./tests/test-aviso.sh                 # 9 pruebas del aviso de responsabilidad
./tests/test-limpieza-host.sh         # 8 pruebas de auditoria-host-linux.sh (marca blanca y recomendación de uso)
./tests/test-firewall-sin-abortar.sh  # 12 pruebas: la fase 0 no aborta sin firewall
./tests/test-guardia-outdir.sh        # 27 pruebas de la guardia de -o
./tests/test-marca-blanca.sh          # el repo no trae datos personales ni de una organización
```

`test-marca-blanca.sh` y `test-limpieza-host.sh` aceptan `MARCA_TERMINOS_ARCHIVO`: la ruta de un archivo local, fuera del repo, con un término propio por línea (nombres de organizaciones, hosts, personas). Sin él, esa parte se omite.

Cada prueba se comprobó rompiendo a propósito el código y viendo que falla. No sustituyen la prueba en un host real.

### No validado todavía [D]
- Una corrida completa de los 9 pasos con root real: hasta que se corra en un host real, el informe de actividad de 30 días y el aviso con terminal real no cuentan como verificados.
- CentOS 7 y Debian 12.
- Huella de la llave de CISOfy contra la publicada por CISOfy.
- Fechas EOL de algunas distribuciones.
- La atribución de "quién" depende de que exista auditd y logs retenidos; si no, el resumen declara INDETERMINADO.

Detalles de la verificación de Lynis: [`vendor/lynis/README.md`](vendor/lynis/README.md).

## auditoria-host-linux.sh

Auditoría de host con una fase 0 de comprobaciones previas y 7 fases de auditoría.

### Marcos de referencia

- CIS Controls v8
- CIS Ubuntu 22.04 Benchmark v2.0.0
- NIST SP 800-53 Rev. 5

### Fases

0. Comprobaciones previas (firewall, acceso fuera de banda, agentes, entre otras): reporta; no aborta.
1. Inventario y postura general
2. Acceso y autenticación (sshd, sudoers, PAM)
3. Red y firewall (ufw/nft/iptables, sysctl, DNS)
4. Logs, monitoreo y tiempo
5. Actualizaciones y paquetes
6. Backups del host
7. Lynis (herramienta externa)

### Uso

```bash
# Copiar al host destino y ejecutar como root
scp auditoria-host-linux.sh usuario@host:/tmp/
ssh usuario@host
sudo bash /tmp/auditoria-host-linux.sh

# Resultado queda en $HOME del host:
#   ~/auditoria-HOSTNAME-AAAA-MM-DD-HHMMSSZ.tar.gz
```

### Opciones

| Opción | Descripción |
|---|---|
| `-h`, `--help` | Ayuda. |
| `-y` | Acepta el aviso de responsabilidad sin preguntar (el aviso se muestra igual). |
| `-o <path>` | Directorio de salida (default: `~/`). |
| `-c <name>` | Nombre del cliente (default: `propio`). |
| `-r <rol>` | Rol del host (default: `other`). |
| `--send-target <usuario@servidor:ruta>` | Envía el paquete a ese destino al terminar. |
| `--skip-lynis` | No ejecuta Lynis. |
| `--no-install` | No intenta instalar paquetes faltantes. |
| `--sin-internet` | Asume sin internet; aborta si falta herramienta. |

## Cómo trabajar los resultados

Recomendación (es una sugerencia, no una exigencia): entregue el paquete a un analista, o a un agente que lea el informe, y que guarde los hallazgos en una base de conocimiento (por ejemplo, un vault de notas con control de versiones). Así queda un historial por host y se puede comparar una auditoría con la siguiente.

El paquete contiene información delicada: guárdelo y compártalo solo con quien esté autorizado. Los scripts repiten esta recomendación al terminar.

## Roadmap

- [ ] Validar `auditoria-root-acceso.sh` con root real (primer host) y en CentOS 7 / Debian 12.
- [ ] Confirmar la huella de CISOfy.
- [ ] Comparación automática contra un baseline recomendado.
- [ ] Generación de tabla maestra P0/P1/P2.

## Licencia

GNU General Public License v3.0 (GPL-3.0) — ver [LICENSE](LICENSE).

### Licencias de terceros

`vendor/lynis/` es Lynis, de CISOfy, bajo GPLv3. Conserva su propia licencia y sus derechos de autor.

## Créditos

- Basado en CIS Ubuntu 22.04 Benchmark v2.0.0.
- Lynis (CISOfy) — herramienta externa de auditoría.
