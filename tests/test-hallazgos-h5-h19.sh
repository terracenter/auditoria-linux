#!/usr/bin/env bash
# test-hallazgos-h5-h19.sh — pruebas de QA para los hallazgos H5..H19 de la revisión de Opus.
# Cada prueba afirma la INVARIANTE SANA: FALLA si el defecto existe, PASA si no existe. Un FAIL aquí
# significa "hallazgo vigente", no un error de la suite. Solo lectura: no instala, no usa red, no usa sudo.
# Uso: ./tests/test-hallazgos-h5-h19.sh [DIR_CON_LOS_SCRIPTS]   (por defecto, la raíz del repo)
#      Para juzgar origin/main: exportar los 3 scripts de origin/main a un directorio y pasarlo.
# Sale 0 solo si no hay hallazgos vigentes.
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$AQUI}"
HOSTS="$SRC/auditoria-host-linux.sh"
ROOTS="$SRC/auditoria-root-acceso.sh"
LANZ="$SRC/auditar-host.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }

for f in "$HOSTS" "$ROOTS" "$LANZ"; do [ -f "$f" ] || { echo "no existe $f"; exit 2; }; done

# nc <archivo>: líneas que no son enteramente comentario, con número de línea.
nc() { awk '$0 !~ /^[[:space:]]*#/ {printf "%d:%s\n", NR, $0}' "$1"; }
# prohibe <id/desc> <archivo> <ERE>: FAIL si alguna línea no-comentario coincide.
prohibe() { local hits; hits="$(nc "$2" | grep -E -- "$3" | cut -c1-160)"
  if [ -z "$hits" ]; then ok "$1"; else bad "$1" "$(basename "$2")  $hits"; fi; }
# exige <desc> <archivo> <ERE>: FAIL si ninguna línea no-comentario coincide.
exige() { if nc "$2" | grep -qE -- "$3"; then ok "$1"; else bad "$1" "$(basename "$2"): no aparece /$3/"; fi; }
# funcion <archivo> <nombre>: cuerpo de una función de nivel superior (hasta la llave de cierre en columna 0).
funcion() { awk -v n="$2" '$0 ~ "^"n"\\(\\)[[:space:]]*\\{" {on=1} on {print} on && /^\}/ {exit}' "$1"; }

# ---- H5: el hash que verifica el paquete viaja por el mismo canal que el paquete; sin firma -------------
# H5 RESUELTO (039bb66, fd7869f). Invariante: la firma se hace en el equipo LOCAL del auditor (gpg --detach-sign
# --armor sobre el paquete bajado a $DEST), se verifica con gpg --verify, el host auditado no firma el paquete ni
# recibe gpg por ssh/scp, y con -e el destino verifica el .sha256 y el sha256 del .asc calculado en LOCAL.
# (Alcance: el host SÍ usa gpg --verify para el tarball de Lynis; eso es otra cosa y no entra en esta invariante.)
# nj <archivo>: comandos sin comentarios y con las líneas de continuación (\) unidas, para ver el comando entero.
nj() { nc "$1" | sed 's/^[0-9]*://' | awk '{ l=$0; if (sub(/\\$/,"",l)) {acc=acc l; next} print acc l; acc="" }'; }
nj "$LANZ" >"$T/lanz.j"
exige   "H5  firma local: gpg --detach-sign --armor sobre el paquete de \$DEST"  "$T/lanz.j" '^[0-9]+:[[:space:]]*if gpg .*--detach-sign.*--armor.*"\$DEST/\$NAME"|^[0-9]+:[[:space:]]*if gpg .*--armor.*--detach-sign.*"\$DEST/\$NAME"'
exige   "H5  firma local: gpg --verify del .asc contra el paquete de \$DEST"     "$T/lanz.j" 'gpg --verify "\$DEST/\$NAME\.asc" "\$DEST/\$NAME"'
prohibe "H5  el host auditado no recibe gpg: ningún ssh/scp del lanzador invoca gpg"  "$T/lanz.j" '(^|[^[:alnum:]_])(ssh|scp)[[:space:]].*[^[:alnum:]_-]gpg([^[:alnum:]_-]|$)'
for f in "$HOSTS" "$ROOTS"; do
  prohibe "H5  $(basename "$f") no firma el paquete (sin gpg --detach-sign/--sign/--clearsign)" "$f" 'gpg[^#|;]*--(detach-sign|clearsign|sign)([[:space:]]|$)'
done
exige   "H5  con -e el destino verifica el .sha256 del paquete"  "$T/lanz.j" 'ssh "\$EHOST".*sha256sum -c \$NAME\.sha256'
exige   "H5  con -e el sha256 del .asc se calcula en LOCAL (no por ssh)"  "$T/lanz.j" '^[0-9]+:[[:space:]]*ASCSUM="\$\(sha256sum "\$DEST/\$NAME\.asc"'
exige   "H5  con -e el destino compara el .asc contra ese sha256 local"  "$T/lanz.j" 'ssh "\$EHOST".*\\"\$ASCSUM  \$NAME\.asc\\" \| sha256sum -c -'

# ---- H6: MANIFEST completo ------------------------------------------------------------------------------
P9="$(funcion "$ROOTS" paso_09_empaquetar)"
[ -n "$P9" ] || bad "H6  no pude extraer paso_09_empaquetar"
if printf '%s\n' "$P9" | grep -qiE 'operador|autoriz'; then ok "H6  MANIFEST registra operador/autorización"
else bad "H6  MANIFEST registra operador/autorización" "paso_09_empaquetar no escribe operador ni autorización"; fi
if printf '%s\n' "$P9" | grep -qE 'find .*sha256sum|sha256sum .*\*|SHA256SUMS|sha256_archivos'; then ok "H6  MANIFEST trae hash por archivo"
else bad "H6  MANIFEST trae hash por archivo" "solo hay sha256 del script y del tar"; fi
exige  "H6  auditoria-host-linux.sh genera MANIFEST"  "$HOSTS" 'MANIFEST'
exige  "H6  la marca de tiempo del root-acceso lleva zona/UTC"  "$ROOTS" '^[0-9]+:TS="\$\(date (-u|.*%z)'
# (hora por comando: NO VERIFICABLE aquí; requiere correr en un host)

# ---- H7: ninguna pregunta ni registro de autorización ---------------------------------------------------
for f in "$HOSTS" "$ROOTS"; do
  exige "H7  $(basename "$f") pregunta/registra 'autorizado por'"  "$f" '[Aa]utorizad[oa] por'
done

# ---- H8: evidencia sensible (sudoers/pam/cron/historiales) sin protección de permisos -------------------
# Los datos completos están DECIDIDOS (D5). La invariante comprobable es la custodia: carpeta de evidencia
# solo para su dueño desde su creación (umask 077) o chmod go-rwx antes de empaquetar.
exige "H8  host-linux: custodia de la evidencia (umask 077 o chmod go-rwx)"  "$HOSTS" 'umask[[:space:]]+0?77|chmod[[:space:]]+(-R[[:space:]]+)?(go-rwx|700|600)[[:space:]]+"?\$\{?OUT_DIR'
exige "H8  root-acceso: copia de historiales solo bajo umask 077"            "$ROOTS" '^[0-9]+:umask[[:space:]]+0?77'

# ---- H9: umask ------------------------------------------------------------------------------------------
for f in "$HOSTS" "$LANZ" "$ROOTS"; do exige "H9  $(basename "$f") fija umask 077" "$f" '^[0-9]+:[[:space:]]*umask[[:space:]]+0?77'; done

# ---- H10: fases 1..6 con "OK" fijo ----------------------------------------------------------------------
hits="$(nc "$HOSTS" | grep -E '^[0-9]+:\| [1-6] — .*\| OK( —[^|]*)? \|[[:space:]]*$' | grep -v '\$(' | cut -c1-120)"
if [ -z "$hits" ]; then ok "H10 estado de fases 1..6 no es texto fijo"; else bad "H10 estado de fases 1..6 no es texto fijo" "$hits"; fi

# ---- H11: grep -c con '|' literal (conteo de URGENTES siempre 0) -----------------------------------------
LINEA="$(nc "$HOSTS" | grep -E 'URGENTES=\$\(' | head -1 | cut -d: -f2-)"
if [ -z "$LINEA" ]; then bad "H11 no encontré la asignación de URGENTES"
else
  CHECKLIST_SUMMARY='C4-ANTIRECON\tWARN\tURGENTE\tBLOQUE 2 ausente\nC5-FAIL2BAN\tWARN\tURGENTE\tfail2ban ausente\nC1-X\tOK\tURGENTE\tbien\n'
  URGENTES=""; eval "$LINEA" 2>/dev/null
  if [ "${URGENTES:-0}" -eq 2 ]; then ok "H11 URGENTES cuenta 2 de 2 WARN/URGENTE (dato: ${URGENTES})"
  else bad "H11 URGENTES cuenta 2 de 2 WARN/URGENTE" "con 2 WARN+URGENTE el script cuenta URGENTES='${URGENTES:-}'  (línea: $LINEA)"; fi
fi

# ---- H12: A && chk OK || chk FAIL ejecuta ambas ramas si chk devuelve != 0 -------------------------------
CHKL="$(nc "$ROOTS" | grep -E '^[0-9]+:[[:space:]]*chk\(\) \{ n=' | head -1 | cut -d: -f2-)"
if [ -z "$CHKL" ]; then bad "H12 no encontré la definición de chk"
else
  n=0; bad_=0; r=/dev/full; eval "$CHKL" 2>/dev/null
  # chk usa la variable 'bad'; se aísla para no pisar el contador de la suite
  ( bad=0; n=0; r=/dev/full; eval "$CHKL"; chk X OK "" 2>/dev/null; exit $? ) ; RC=$?
  if [ "$RC" -eq 0 ]; then ok "H12 chk devuelve 0 aunque falle la escritura (el patrón A && chk OK || chk FAIL es seguro)"
  else bad "H12 chk devuelve 0 aunque falle la escritura" "con el destino no escribible chk devuelve rc=$RC: en 'A && chk OK || chk FAIL' correrían las DOS ramas (latente: requiere fallo de escritura)"; fi
fi

# ---- H13: /tmp fijo, y comandos de red con --sin-internet ------------------------------------------------
prohibe "H13 sin mktemp -d /tmp literal (usar \${TMPDIR:-/tmp} o el OUT_DIR)" "$HOSTS" 'mktemp[[:space:]]+-d[[:space:]]+/tmp/'
# Invariante de la promesa de --sin-internet: 'dnf check-update' debe estar bajo guardia de SIN_INTERNET.
DNFL="$(nc "$HOSTS" | grep -E 'dnf check-update' | head -1 | cut -d: -f1)"
if [ -z "$DNFL" ]; then ok "H13 no hay dnf check-update"
else
  if awk -v l="$DNFL" 'NR>=l-12 && NR<=l && /SIN_INTERNET|NO_INSTALL/ {f=1} END{exit !f}' "$HOSTS"; then ok "H13 dnf check-update bajo guardia --sin-internet"
  else bad "H13 dnf check-update bajo guardia --sin-internet" "host-linux:$DNFL corre dnf check-update sin consultar SIN_INTERNET"; fi
fi
# (si 'dnf check-update' o 'lynis update info' salen a la red: NO VERIFICABLE aquí)

# ---- H14: StrictHostKeyChecking=accept-new --------------------------------------------------------------
prohibe "H14 sin StrictHostKeyChecking=accept-new" "$HOSTS" 'StrictHostKeyChecking=accept-new'

# ---- H15: '. /etc/os-release' a nivel superior (ejecuta/pisa variables del script) -----------------------
prohibe "H15 host-linux no hace source de /etc/os-release en el shell principal" "$HOSTS" '^[0-9]+:[[:space:]]*(\.|source)[[:space:]]+/etc/os-release'
prohibe "H15 root-acceso no hace source de /etc/os-release en el shell principal" "$ROOTS" '^[0-9]+:[[:space:]]*(\.|source)[[:space:]]+/etc/os-release'

# ---- H16: opciones con valor sin valor: deben abortar sin dejar rastro ------------------------------------
for o in -o -c -r --send-method --send-target; do
  rm -rf "$T/h"; mkdir "$T/h"
  ( cd "$T/h" && HOME="$T/h" timeout 10 bash "$HOSTS" "$o" </dev/null >"$T/out" 2>"$T/err" ); RC=$?
  RASTRO="$(find "$T/h" -mindepth 1 | head -3)"
  if [ "$RC" -ne 0 ] && [ -z "$RASTRO" ]; then ok "H16 host-linux $o sin valor aborta (rc=$RC) sin crear archivos"
  else bad "H16 host-linux $o sin valor aborta sin crear archivos" "rc=$RC rastro=[$RASTRO]"; fi
done
# mensaje legible (no el críptico '$2: unbound variable')
if grep -q 'unbound variable' "$T/err" 2>/dev/null; then
  bad "H16 el error por valor faltante es legible" "mensaje actual: $(head -1 "$T/err")"
else ok "H16 el error por valor faltante es legible"; fi

# ---- H17: lanzador ---------------------------------------------------------------------------------------
prohibe "H17 el paquete no se elige con 'ls | head -1'" "$LANZ" 'ls [^|]*\|[[:space:]]*head -1'
# rm -rf remoto solo con nombres fijos y RDIR derivado de la fecha (sin entrada del usuario)
if nc "$LANZ" | grep -qE 'RDIR="salida-\$TS"' && nc "$LANZ" | grep -qE '^[0-9]+:TS="\$\(date \+%Y%m%d-%H%M%S\)"'; then
  ok "H17 rm -rf remoto limitado a nombres fijos + RDIR derivado de date"
else bad "H17 rm -rf remoto limitado a nombres fijos + RDIR derivado de date"; fi
exige  "H17 chmod 600 también para el .sha256 descargado" "$LANZ" 'chmod 600 .*\.sha256'
# (permiso real del .sha256 tras scp: NO VERIFICABLE aquí; requiere host)

# ---- H18: datos fijos y textos viejos --------------------------------------------------------------------
prohibe "H18 sin latest_point/latest_checked fijos en el script" "$HOSTS" 'local latest_(point|checked)='
prohibe "H18 sin 'CIS Ubuntu 22.04' para cualquier distro"       "$HOSTS" 'CIS Ubuntu 22\.04'
prohibe "H18 sin la marca vieja '[D] huella por confirmar'"       "$ROOTS" 'huella por confirmar'

# ---- H19: robustez de shell -------------------------------------------------------------------------------
for f in "$HOSTS" "$ROOTS" "$LANZ"; do
  if nc "$f" | grep -qE '^[0-9]+:set -u' && nc "$f" | grep -qE '^[0-9]+:set -o pipefail'; then ok "H19 $(basename "$f") usa set -u y pipefail"
  else bad "H19 $(basename "$f") usa set -u y pipefail"; fi
done
prohibe "H19 rsync sin flag repetido (-razuz)" "$HOSTS" 'rsync[^#]*-[a-z]*z[a-z]*z[a-z]*[[:space:]]'
# (set -e ausente es deliberado: 'Ningún check aborta la auditoría'; estados NO/FAIL y emoji: NO VERIFICABLE aquí)

echo "----"
printf '%d pruebas, %d fallas (hallazgos vigentes) sobre %s\n' "$N" "$FAIL" "$SRC"
RC=0; [ "$FAIL" -eq 0 ] || RC=1
printf 'RC=%d\n' "$RC"
exit "$RC"
