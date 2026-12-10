#!/usr/bin/env bash
# test-h2-no-borrar-evidencias.sh — prueba de QA para H2 (revisión de Opus): con -y o sin TTY el script no debe
# borrar evidencias previas. Invariante: las carpetas auditoria-<host>-* sembradas siguen existiendo, con el
# mismo hash, después de correr. FALLA si H2 es real, PASA cuando se corrija. No usa sudo ni toca el HOME real.
# Cómo llega al código de limpieza sin ser root: `unshare -Ur` ($EUID=0 real; el script ya no acepta shims de id ni
# PATH heredado), HOME falso y USER inexistente (INVOKER_HOME=$HOME). La auditoría posterior se corta por timeout.
# Uso: ./tests/test-h2-no-borrar-evidencias.sh [DIR_CON_LOS_SCRIPTS]
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$AQUI}"
HOSTS="$SRC/auditoria-host-linux.sh"; ROOTS="$SRC/auditoria-root-acceso.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/h2.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ -f "$HOSTS" ] && [ -f "$ROOTS" ] || { echo "faltan scripts en $SRC"; exit 2; }

FH="$T/home"; HN="$(hostname 2>/dev/null || echo unknown)"
PREV="auditoria-$HN-2026-01-01-000000Z"
mkdir -p "$FH"
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }

siembra() { rm -rf "$FH"; mkdir -p "$FH/$PREV/logs"
  printf 'evidencia-uno\n' >"$FH/$PREV/logs/a.log"
  printf 'evidencia-dos\n' >"$FH/$PREV/MANIFEST.txt"; }
# hashes: sha256 de cada archivo de la evidencia previa (vacío si ya no existe)
hashes() { ( cd "$FH" 2>/dev/null && sha256sum "$PREV/logs/a.log" "$PREV/MANIFEST.txt" 2>/dev/null ); }

# lanza <args...>: sin TTY (setsid + stdin /dev/null), HOME falso, shims; deja RC en $RC
lanza() {
  ( cd "$FH" && env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 25 setsid -w unshare -Ur bash "$HOSTS" -o "$FH/salida-nueva" --skip-lynis --sin-internet "$@" </dev/null >"$T/out" 2>"$T/err" )
  RC=$?
}

corre() { # $1=etiqueta ; resto = argumentos
  local et="$1"; shift; siembra; local antes despues
  antes="$(hashes)"
  lanza "$@"
  despues="$(hashes)"
  printf 'INFO  %s: rc=%s  archivos previos antes=%s después=%s\n' "$et" "$RC" "$(printf '%s\n' "$antes" | grep -c .)" "$(printf '%s\n' "$despues" | grep -c .)"
  if ! grep -q 'Out dir:' "$T/out"; then
    bad "H2 $et: el script llegó al punto posterior a la limpieza" "no apareció 'Out dir:'; rc=$RC; $(head -3 "$T/err")"; return; fi
  if [ -n "$antes" ] && [ "$antes" = "$despues" ]; then ok "H2 $et: evidencias previas intactas (hash igual)"
  else bad "H2 $et: evidencias previas intactas (hash igual)" "antes: $(printf '%s\n' "$antes" | grep -c .) archivos; después: $(printf '%s\n' "$despues" | grep -c .)
$(grep -E 'Limpiada|Conservando|Borrando' "$T/out" | head -3)"; fi
}
corre "-y sin TTY" -y

# Sin -y y sin TTY el script aborta en el aviso: no llega a la limpieza, pero tampoco debe haber borrado nada
siembra; a="$(hashes)"; lanza
[ "$a" = "$(hashes)" ] && ok "H2 sin -y y sin TTY: aborta (rc=$RC) y las evidencias previas quedan intactas" \
  || bad "H2 sin -y y sin TTY: evidencias previas intactas" "rc=$RC"

# Control: --no-cleanup demuestra que la prueba distingue conservar de borrar (debe conservar y llegar al punto)
siembra; a="$(hashes)"; lanza -y --no-cleanup
if [ -n "$a" ] && [ "$a" = "$(hashes)" ] && grep -q 'Out dir:' "$T/out"; then ok "CTRL --no-cleanup conserva y llega al punto de la limpieza (rc=$RC)"
else bad "CTRL --no-cleanup conserva" "rc=$RC"; fi

# root-acceso: necesita root real; solo se comprueba estáticamente que no borra corridas previas y que nombra con timestamp
nc() { awk '$0 !~ /^[[:space:]]*#/ {printf "%d:%s\n", NR, $0}' "$1"; }
PAT='rm -[a-z]*r[a-z]* .*(auditoria-|\$OUT_BASE|\$EVID)'
if nc "$ROOTS" | grep -qE "$PAT"; then bad "H2 root-acceso no borra evidencias previas (estático)" "$(nc "$ROOTS" | grep -E "$PAT" | head -3)"
else ok "H2 root-acceso no borra evidencias previas (estático; runtime NO VERIFICABLE sin root)"; fi
if nc "$ROOTS" | grep -qE 'EVID="\$OUT_BASE/auditoria-root-\$\{HOST\}-\$\{TS\}"' && nc "$ROOTS" | grep -qE 'mkdir "\$EVID"'; then
  ok "H2 root-acceso: carpeta nueva con timestamp y mkdir sin -p (no reutiliza)"
else bad "H2 root-acceso: carpeta nueva con timestamp"; fi
echo "----"
printf '%d pruebas, %d fallas (hallazgos vigentes) sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
