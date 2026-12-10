# vendor/lynis

Lynis 3.1.7 (tarball oficial de CISOfy), usado por el menú de auditoría para correr sin instalar nada en el host.

- Origen: https://downloads.cisofy.com/lynis/lynis-3.1.7.tar.gz (release https://github.com/CISOfy/lynis/releases/tag/3.1.7, 2026-06-25)
- Firma: `lynis-3.1.7.tar.gz.asc`, verificada con `cisofy-software.pub`
- Huella primaria de la llave: `84FA A998 3B24 AEF2 4D6C  87F1 FEBB 7D18 1257 6482`
- Subllave de firma que firmó 3.1.7: `3E82 FB7C 68F5 7341 349E  D2C1 7A9A 1D9D 5B27 C6D3`
- Contraste con fuente oficial (2026-12-02): el registro DNS TXT `cisofy-software-key.cisofy.com`, que CISOfy cita en https://cisofy.com/documentation/lynis/ (sección "Verification - Signature"), publica la huella `3E82 FB7C 68F5 7341 349E D2C1 7A9A 1D9D 5B27 C6D3`. Es la subllave de firma de `cisofy-software.pub`, cuya llave primaria es la `84FA…6482` fijada en el script (`gpg --verify` la muestra como "Primary key fingerprint"). Verificar: `dig +short TXT cisofy-software-key.cisofy.com`
- La página de documentación de CISOfy aún muestra una llave de 2014 (`73AC 9FC5 5848 E977 024D 1A61 429A 566F D5B7 9251`, uid security@cisofy.com). No firma esta versión; la firma de 3.1.7 la verifica la llave de arriba.
- El `.asc` y el tarball de este directorio son idénticos a los de https://downloads.cisofy.com/lynis/ (mismo SHA256 y `cmp` del `.asc`).
- Integridad: `SHA256SUMS` (CISOfy no publica .sha256)
- Licencia de Lynis: GPLv3 (https://github.com/CISOfy/lynis/blob/master/LICENSE)
- Plugins: el tarball 3.1.7 solo trae `plugins/README` y `plugins/custom_plugin.template`, cubiertos por la GPLv3 de Lynis; no incluye plugins de la comunidad. El README de plugins del repo oficial indica que los plugins de la comunidad están bajo una licencia restringida: si se vendorizan algunos en el futuro, hay que revisar su licencia antes.

Verificar: `sha256sum -c SHA256SUMS`

## Verificación en el script
`auditoria-root-acceso.sh` (paso 7) NO confía en los archivos de esta carpeta: tiene fijados el nombre `lynis-3.1.7.tar.gz`, su SHA256 y la huella primaria `84FAA9983B24AEF24D6C87F1FEBB7D1812576482` (comprobada con `VALIDSIG`). Sin `gpg` en el host, o con firma/huella distinta, Lynis NO se ejecuta. Al actualizar Lynis hay que cambiar esos valores en el script.
Lynis corre con un perfil propio (`skip-upgrade-test`, sin NETW-2705 ni PKGS-7383) para no salir a la red; aun así escribe `/var/run/lynis.pid` y temporales en `/tmp`.
