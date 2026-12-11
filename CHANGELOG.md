# Changelog

Todos los cambios relevantes de este repo se documentan en este archivo.

El formato sigue Keep a Changelog y versionado semántico cuando aplique.

## [Unreleased]

### Added (publicación)

- `install.sh`: instalador por `curl`. Verifica la firma GPG de `SHA256SUMS` contra el fingerprint fijado en el script y luego el SHA256 del paquete; no extrae nada si algo no coincide.
- `scripts/construir-release.sh`: construye `auditoria-linux.tar.gz` y `SHA256SUMS` de forma reproducible.
- `.github/workflows/release.yml`: crea un borrador de release con el paquete, `SHA256SUMS` e `install.sh`. La firma la hace el mantenedor a mano; la llave nunca está en el CI.
- `tests/test-release.sh` (40 pruebas) y `tests/test-instalador-gpg.sh` (15 pruebas).
- README: fingerprint de la llave de firma (pendiente), verificación manual y limitaciones conocidas.

### Fixed (revisión de QA del instalador)

- `install.sh` rechaza firmas de llaves expiradas o revocadas, y exige que la firma la haya hecho la llave fijada.
- `install.sh` rechaza paquetes con nodos especiales (enlaces, dispositivos, fifos) y, si la extracción falla, borra el destino que esa corrida creó (un destino vacío preexistente se conserva).
- `release.yml` adjunta `install.sh` a la release.
- El fingerprint solo se fija dentro del script (se quita `AUDITORIA_FPR`); `-h` funciona con `curl | bash`; las descargas usan solo https.
- Limitaciones declaradas: sin protección contra rollback; acciones del workflow fijadas por etiqueta.

### Fixed (H7 a H19) y marca blanca

- H7: la pregunta de autorización es "Autorizado por (quién autorizó la auditoría)".
- H8, H9: `umask 077` en `auditoria-host-linux.sh` y `auditar-host.sh`.
- H10, H11: el estado de las fases 1 a 6 del `RESUMEN-EJECUTIVO.md` se calcula con la evidencia presente; el conteo de URGENTES sale del resumen del checklist.
- H12: los `chk()` de `auditoria-root-acceso.sh` no abortan si falla la escritura.
- H13: directorios temporales con `mktemp -d`; con `--sin-internet` no se ejecuta `dnf check-update`.
- H14, H19: se quita `StrictHostKeyChecking=accept-new` de scp y rsync; la primera conexión a un host desconocido pide confirmar la llave. rsync usa `-razu`.
- H15: `/etc/os-release` se lee en subshell, sin contaminar variables.
- H16: las opciones `-o`, `-c`, `-r`, `--send-method` y `--send-target` exigen valor.
- H17: `auditar-host.sh` elige el paquete remoto por glob y `chmod 600` del `.sha256`.
- H18: sin punto de release ni fecha fijos de Debian en el código; sin la marca "huella por confirmar".
- Marca blanca: `tests/test-marca-blanca.sh` (términos privados por `MARCA_TERMINOS_ARCHIVO`, fuera del repo).

### Fixed (H6)

- El `MANIFEST.txt` de `auditoria-root-acceso.sh` y el nuevo de `auditoria-host-linux.sh` registran operador, autorización y ticket, el usuario del sistema, la hora en UTC con zona explícita y el sha256 de cada archivo de la evidencia (excepto el propio MANIFEST).
- Operador, autorización y ticket son preguntas opcionales del script (no opciones de línea de comandos). Con terminal se muestra un resumen para revisar y confirmar; con `-y` o sin terminal no se pregunta. Lo vacío se registra como "no registrada".
- La marca de tiempo del paquete de `auditoria-root-acceso.sh` ahora es UTC (`AAAAMMDDTHHMMSSZ`); cambia el nombre de la carpeta y del `.tar.gz`.
- `auditoria-host-linux.sh` sella `logs/consolidated.log` antes de calcular su hash: tras el sellado, ownership y empaquetado salen solo por pantalla. El MANIFEST declara `log_consolidado_sellado=si|no`. Antes, bajo `sudo`, `sha256sum -c` fallaba en ese archivo. Los fds originales se guardan en 7 y 8 (el 3 es el terminal de las preguntas).
- Versión 0.15.0 en los tres scripts, `VERSION`, README y ROADMAP. `tests/test-h6-manifest.sh` (51 pruebas).

### Fixed (H5)

- `auditar-host.sh` firma el paquete en tu equipo con la llave GPG por defecto (`<paquete>.tar.gz.asc`, junto al paquete), verifica la firma y, con `-e`, envía paquete, `.sha256` y `.asc`. Sin gpg o sin llave secreta termina con `RESULTADO: FALLO`.

## [0.14.0]

### Added (estructura del repositorio)

- `docs/` con los estándares de presentación en GitHub, aprobación de PRs y protección de ramas.
- Diagrama del flujo de auditoría (`docs/flujo-auditoria.html` y `.svg`), enlazado desde los dos README.
- Badges de licencia, estado y stack en `README.md` y `README.en.md`.

### Changed (versión única 0.14.0)

- Los tres scripts (`auditoria-host-linux.sh`, `auditoria-root-acceso.sh`, `auditar-host.sh`) muestran la misma versión que el archivo `VERSION`. Al publicar una versión nueva se cambian los cuatro a la vez; una prueba lo comprueba.

### Changed (auditoria-root-acceso.sh)

- Muestra su versión al arrancar y con `--version`/`-V`.
- Con `sudo`, la carpeta de evidencia, el `.tar.gz` y el `.sha256` quedan con el dueño de quien ejecutó (`SUDO_USER`), no de root. `tests/test-version-dueno.sh` (20 pruebas, verificadas por mutación).

## [0.13.1]

### Fixed (auditoria-root-acceso.sh 0.12.1)

- Sin indicador de progreso (#1): cada paso anuncia `[N/9] <nombre> ... iniciando (HH:MM:SS)` y al terminar su duración; los pasos 7 (Lynis) y 8 (actividad de 30 días) avisan `... sigue trabajando (Ns)` cada 15 s. `tests/test-progreso.sh` (27 pruebas, verificadas por mutación).

### Added (instalador)

- `install.sh`: instalador con `curl`; descarga el paquete de la release, verifica el SHA256 de `SHA256SUMS` y rechaza paquetes con rutas inseguras o enlaces. `tests/test-instalador.sh` (13 pruebas, verificadas por mutación).
- Plantillas de `.github/` genéricas; se retiran los `docs/` internos.

### Fixed (auditoria-host-linux.sh 2026.12.01-1)

- **La Fase 0 abortaba (`exit 3`) si no detectaba firewall.** Una auditoría reporta, recomienda e informa; no se detiene por lo que encuentre. El Check #2 ya no aborta: sin firewall registra `C2-FIREWALL` en FAIL/CRITICO (hallazgo P0), informa el sistema operativo detectado y la recomendación, y la auditoría sigue por todas las fases (también en Linux viejo, p. ej. Ubuntu 20.04).
- Detección más robusta: revisa a la vez ufw, firewalld, nftables (cualquier `table`, no solo `inet`), iptables e ip6tables, e informa cuáles hay. `iptables -S` ya no cuenta como firewall solo por las políticas `-P ... ACCEPT` que existen siempre (falso positivo); cuenta con reglas `-A` o política DROP/REJECT.
- Tests: `tests/test-firewall-sin-abortar.sh` (12 pruebas con comandos simulados, bajo `set -u` y `pipefail`); fallaba 9 de 12 con el código anterior.

### Fixed (auditoria-host-linux.sh 2026.11.11-2)

- La sección "Recomendaciones / tareas detectadas" decía "Sin recomendaciones" aunque Lynis no hubiera corrido o la Fase 0 tuviera WARN. Además miraba archivos de `OUT_DIR` ya borrado. Ahora `recomendaciones_reunir` corre antes de empaquetar y lista: Lynis omitido/no ejecutado, checks WARN/FAIL de la Fase 0 (excepto INFO), advertencias de Lynis y los `.md` de revisión. Tests: 4 casos nuevos en `tests/test-guardia-outdir.sh`.

### Fixed / Changed (auditoria-host-linux.sh 2026.11.11-1)
- **Bug grave de `-o/--output-dir`:** el script empaquetaba y luego hacía `rm -rf` de esa carpeta; con `-o ~` borraba el HOME del operador. Ahora una guardia previa rechaza (exit 2) `/`, rutas de primer nivel, el HOME, cualquier ancestro del HOME, archivos y carpetas con contenido; la ayuda de `-o` aclara que es la carpeta de trabajo, no un directorio padre.
- **Lynis en Linux viejo** (referencia Ubuntu 20.04 y 22.04; Debian <=11; RHEL-like <=7): la Fase 7 usa el tarball de `vendor/lynis/` (3.1.7), verificado con SHA256 y huella GPG fijados en el script, extraído en `/tmp` y borrado al terminar. No instala nada ni usa red, por lo que funciona con `--no-install` y `--sin-internet`. Si falta `vendor/` o `gpg`, cae al Lynis del sistema o a `apt-get install` como antes. No se descarga nada de GitHub: su release no publica checksums.
- `tests/test-guardia-outdir.sh` (23 pruebas), verificado por mutación.

### Changed / Added (auditoria-root-acceso.sh 0.12.0, marca blanca)

- **Principio: auditar es leer, reportar y, al final, recomendar.** Se eliminó toda lista de usuarios autorizados y todo juicio contra políticas escritas en el código. El paso 2 reporta los usuarios con acceso (login, UID 0, sudo, shell, llaves) como hechos, con su origen; la BANDERA ROJA queda solo para root activo.
- Agentes de monitoreo e inventario (Zabbix, GLPI): se reportan como datos (instalado/activo) en el paso 1 y en el check C8 de `auditoria-host-linux.sh`; su ausencia es solo una recomendación general.
- **Aviso de responsabilidad** al iniciar (pide `si`; `-y`/`--yes` lo muestra igual y lo da por aceptado) y en la primera página del informe.
- **Paso 8 nuevo: informe de actividad de 30 días** (`08-actividad-30-dias.md` y `.tsv`; columnas `fecha-hora`, `usuario`, `comando`, `resumen`, `fuente`, `verificable`). Usa la mejor fuente disponible (auditd > registro de sudo > logins > `.bash_history` con fecha, marcado no verificable). Cada fila lleva fecha y hora completas. Las claves halladas en comandos salen en claro, arriba del informe y en pantalla. Empaquetar pasa a ser el **paso 9**; el lanzador 0.3.0 y las pruebas verifican "los 9 pasos".
- `auditoria-host-linux.sh`: sin rutas ni nombres propios; textos neutros; recomendación de uso (entregar el paquete a un analista o agente que guarde los hallazgos en una base de conocimiento); el destino de envío es la opción `--send-target`.
- Tests con datos ficticios (`alice`, `bob`, `192.0.2.x`): `test-usuarios.sh`, `test-agentes.sh`, `test-actividad.sh`, `test-aviso.sh`, `test-limpieza-host.sh`, `test-lanzador.sh`.
- `tests/test-marca-blanca.sh`: falla si el repo trae correos reales, rutas `/home/<usuario>`, referencias a un vault, IPv4 reales o los términos propios que indique `MARCA_TERMINOS_ARCHIVO` (archivo local, fuera del repo).


### Added (0.13.0)
- `auditoria-root-acceso.sh` 0.11.0, paso 2: BANDERA ROJA solo si root está activo (SSH permite login, contraseña sin bloquear o llaves en `authorized_keys`). Deja `.banderas-rojas` en el paquete y `BANDERAS_ROJAS=N` en `02-resumen.txt`. Los usuarios con acceso se reportan como hechos (ver 0.12.0).
- `auditar-host.sh` 0.3.0: muestra las banderas rojas en el paso 6 y un aviso `ATENCIÓN` al final; no cambia el resultado OK/FALLO de la auditoría.
- `tests/test-usuarios.sh` (32 pruebas) y 3 pruebas nuevas en `tests/test-lanzador.sh` (39); verificadas por mutación (7 mutaciones, todas detectadas).
- Documentación estándar del repo: `README.en.md`, `SECURITY.md`, `CONTRIBUTING.md`, `ROADMAP.md` y plantillas de `.github/`.

### Changed (0.12.0)
- `auditar-host.sh` 0.2.0: se elimina la pregunta de borrar `~/auditoria/`. Si el paquete queda verificado en el equipo del operador (y en el destino de `-e`, si se dio), el lanzador borra del host solo lo que él copió y generó; si algo falla, no borra nada.
- Nueva opción `-e usuario@servidor:ruta`: envía el paquete por `scp` y verifica allí el SHA256. Sin `-e`, pregunta a dónde enviarlo (Enter = no enviar; hasta 3 intentos si el destino es inválido). Un destino mal formado se rechaza antes de abrir ninguna conexión.
- El paquete se deja por defecto en `auditorias/` (junto al lanzador, permisos 700, ignorada por git) en vez de la carpeta actual.
- `-h` imprime la cabecera completa (antes cortaba la frase).
- `tests/test-lanzador.sh` pasa a 36 pruebas, verificadas por mutación.

### Added (0.11.0)
- `auditar-host.sh` 0.1.0 (`[BORRADOR]`): lanzador de un solo comando para soporte nivel 1. Corre en el equipo del operador: copia el script y `vendor/` al host, ejecuta la auditoría con `sudo` de su usuario, trae el `.tar.gz`, verifica SHA256 y que los 8 pasos se ejecutaron, y termina con `RESULTADO: OK` o `FALLO`. Reutiliza una sola conexión SSH, valida el destino y no guarda credenciales. Probado solo con ssh/scp falsos; falta SSH real.
- `tests/test-lanzador.sh` (21 pruebas) y `tests/test-agentes.sh` (13 pruebas): sin red ni host real, con comandos falsos; verificadas por mutación.

### Added (0.10.0)
- Paso 1: detecta Zabbix agent (`zabbix-agent2`/`zabbix-agent`) y cliente GLPI (`glpi-agent`) por paquete, binario, unidad systemd y configuración. Estados `activo`, `instalado-inactivo` o `no`; deja `.zabbix` y `.glpi` en la evidencia en la evidencia; se reportan como hechos, sin juzgar contra ninguna política. De la configuración solo copia directivas no secretas (sin PSK, usuarios, contraseñas ni proxy) y enmascara credenciales dentro de URLs.

### Added
- `auditoria-root-acceso.sh` 0.9.0 (`[BORRADOR]`, sin validar con root real): menú de pasos de solo lectura (8 en esa versión; hoy son 9)
  (preflight, acceso a root y quién lo habilitó, SSH, sudo/PAM/su, firewall, Fail2ban, Lynis, empaquetado)
  con criterio CIS Level 2. Opciones `--all` y `-o DIR`.
- `vendor/lynis/`: Lynis 3.1.7 vendorizado; el script verifica SHA256, firma GPG y huella fijados antes de ejecutarlo.
- `CHANGELOG.md` y `VERSION`.
- README: sección con el procedimiento paso a paso para soporte nivel 1.

### Changed
- README reorganizado: dos herramientas (`auditoria-root-acceso.sh` y `auditoria-host-linux.sh`).
