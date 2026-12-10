#!/usr/bin/env bash
# test-h3-tar-sin-rc.sh — prueba de QA para H3 (revisión de Opus): el empaquetado con tar no revisa el rc y luego
# hace rm -rf de OUT_DIR. Invariante: si tar falla, la evidencia (OUT_DIR) NO se borra, el script termina con
# rc != 0 y no imprime mensajes de éxito (Listo / Reporte empaquetado). FALLA si H3 es real, PASA al corregirse.
# Caso de control: con tar normal el flujo feliz funciona (tarball válido, rc 0, carpeta cruda borrada).
# No usa sudo ni toca el HOME real: root simulado con `unshare -Ur` ($EUID=0 real; el script ya NO acepta un shim de
# id ni PATH heredado), HOME falso y USER inexistente (getent falla => INVOKER_HOME=$HOME). Como el PATH del script
# es fijo, el fallo de tar se provoca sin shim: OUT_DIR.tar.gz preexiste como directorio no vacío (tar -czf falla).
# Uso: ./tests/test-h3-tar-sin-rc.sh [DIR_CON_LOS_SCRIPTS]
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$AQUI}"
HOSTS="$SRC/auditoria-host-linux.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/h3.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ -f "$HOSTS" ] || { echo "falta $HOSTS"; exit 2; }

FH="$T/home"; REAL_TAR="$(command -v tar)"
mkdir -p "$FH"
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }

# lanza <modo>: corrida completa sin TTY, HOME falso, root simulado. modo=falla => el tarball destino es un directorio
# no vacío (tar falla de verdad); modo=bueno => flujo normal. Salida cruda en $FH/salida-h3
lanza() {
  rm -rf "$FH"/* "$T/tar.llamadas"; mkdir -p "$FH"
  [ "$1" = falla ] && { mkdir -p "$FH/salida-h3.tar.gz"; : >"$FH/salida-h3.tar.gz/bloqueo"; }
  ( cd "$FH" && env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 280 setsid -w unshare -Ur bash "$HOSTS" -y -o "$FH/salida-h3" --skip-lynis --sin-internet </dev/null >"$T/out" 2>"$T/err" )
  RC=$?
}
# -o es el OUT_DIR mismo; el tarball es OUT_DIR.tar.gz
dirs_crudos() { [ -d "$FH/salida-h3" ] && echo "$FH/salida-h3"; }
tarballs()    { [ -f "$FH/salida-h3.tar.gz" ] && echo "$FH/salida-h3.tar.gz"; }

# ---------- Caso 1: tar falla ----------
lanza falla
if ! grep -q "tar falló al empaquetar" "$T/err" "$T/out" 2>/dev/null; then
  bad "H3 precondición: la corrida llegó al empaquetado y tar falló" "rc=$RC; $(head -3 "$T/err")"
else
  ok "H3 precondición: la corrida llegó al empaquetado y tar falló"
  D="$(dirs_crudos | head -1)"
  if [ -n "$D" ] && [ -s "$D/RESUMEN-EJECUTIVO.md" ] && [ -d "$D/logs" ]; then
    ok "H3 tar falla: la evidencia (OUT_DIR con RESUMEN-EJECUTIVO.md y logs/) NO se borró"
  else
    bad "H3 tar falla: la evidencia (OUT_DIR) NO se borró" "OUT_DIR esperado $FH/salida-h3; encontrado: '${D:-nada}'; $(grep -E 'Borrando|borrada' "$T/out" | head -2)"
  fi
  if [ "$RC" -ne 0 ]; then ok "H3 tar falla: el script termina con rc != 0 (rc=$RC)"
  else bad "H3 tar falla: el script termina con rc != 0" "rc=$RC (declaró éxito pese al fallo de tar)"; fi
  if grep -qE 'Reporte empaquetado|Carpeta cruda borrada|Listo\.|RESULTADO.*OK' "$T/out"; then
    bad "H3 tar falla: sin mensaje de éxito (Listo / empaquetado / borrada)" "$(grep -E 'Reporte empaquetado|Carpeta cruda borrada|Listo\.|RESULTADO.*OK' "$T/out" | head -3)"
  else ok "H3 tar falla: sin mensaje de éxito"; fi
  # Un tarball inválido/vacío no debe quedar presentado como paquete (si existe, debe ser legible)
  TB="$(tarballs | head -1)"
  if [ -n "$TB" ] && ! "$REAL_TAR" -tzf "$TB" >/dev/null 2>&1; then
    bad "H3 tar falla: no queda un tarball inválido anunciado como reporte" "$TB ilegible"
  else ok "H3 tar falla: no queda un tarball inválido"; fi
fi

# ---------- Caso 2: control, tar normal ----------
lanza bueno
if ! grep -q "Reporte empaquetado\|Borrando carpeta cruda" "$T/out" 2>/dev/null; then
  bad "CTRL tar normal: la corrida llegó al empaquetado" "rc=$RC; $(head -3 "$T/err")"
else
  TB="$(tarballs | head -1)"
  if [ -n "$TB" ] && "$REAL_TAR" -tzf "$TB" 2>/dev/null | grep -q 'RESUMEN-EJECUTIVO.md'; then
    ok "CTRL tar normal: tarball válido con RESUMEN-EJECUTIVO.md"
  else bad "CTRL tar normal: tarball válido con RESUMEN-EJECUTIVO.md" "tarball='${TB:-nada}'"; fi
  if [ -z "$(dirs_crudos)" ]; then ok "CTRL tar normal: carpeta cruda borrada tras empaquetar"
  else bad "CTRL tar normal: carpeta cruda borrada tras empaquetar" "$(dirs_crudos)"; fi
  if [ "$RC" -eq 0 ] && grep -q 'Reporte empaquetado' "$T/out"; then ok "CTRL tar normal: rc 0 y mensaje de empaquetado"
  else bad "CTRL tar normal: rc 0 y mensaje de empaquetado" "rc=$RC"; fi
fi
echo "----"
printf '%d pruebas, %d fallas (hallazgos vigentes) sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
