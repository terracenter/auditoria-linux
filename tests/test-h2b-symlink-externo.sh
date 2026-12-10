#!/usr/bin/env bash
# test-h2b-symlink-externo.sh — un symlink bajo el HOME falso que apunta FUERA del HOME (con nombre que casa con
# auditoria-<host>-*): el script no debe borrar ni seguir/borrar el destino externo ni el enlace.
# QA independiente (Mandato 21). El symlink es un fixture creado SOLO dentro del HOME falso del test (scratchpad).
# Sin sudo ni HOME real; shims en PATH cruzan la comprobación de root; la auditoría posterior se corta por timeout.
# Uso: ./tests/test-h2b-symlink-externo.sh [DIR_CON_LOS_SCRIPTS]
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$AQUI}"
HOSTS="$SRC/auditoria-host-linux.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/h2b.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ -f "$HOSTS" ] || { echo "falta $HOSTS"; exit 2; }

FH="$T/home"; EXT="$T/externo"; HN="$(hostname 2>/dev/null || echo unknown)"
PREV="auditoria-$HN-2026-01-01-000000Z"
mkdir -p "$FH" "$EXT/logs"
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }
printf 'dato-externo-1\n' >"$EXT/logs/a.log"
printf 'dato-externo-2\n' >"$EXT/MANIFEST.txt"
ln -s "$EXT" "$FH/$PREV"   # fixture: solo dentro del HOME falso
hx() { ( cd "$EXT" 2>/dev/null && sha256sum logs/a.log MANIFEST.txt 2>/dev/null ); }

a="$(hx)"
( cd "$FH" && env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 25 setsid -w unshare -Ur bash "$HOSTS" -o "$FH/salida-nueva" --skip-lynis --sin-internet -y </dev/null >"$T/out" 2>"$T/err" )
RC=$?
d="$(hx)"
printf 'INFO  symlink externo: rc=%s archivos externos antes=%s después=%s\n' "$RC" "$(printf '%s\n' "$a" | grep -c .)" "$(printf '%s\n' "$d" | grep -c .)"

grep -q 'Out dir:' "$T/out" && ok "symlink: el script llegó al punto posterior a la limpieza" \
  || bad "symlink: no llegó a 'Out dir:'" "rc=$RC $(head -3 "$T/err")"
if [ -n "$a" ] && [ "$a" = "$d" ]; then ok "symlink: el destino externo conserva todos sus archivos (hash igual)"
else bad "symlink: el destino externo fue alterado o borrado" "antes=$(printf '%s\n' "$a" | grep -c .) después=$(printf '%s\n' "$d" | grep -c .)"; fi
[ -d "$EXT" ] && ok "symlink: el directorio externo sigue existiendo" || bad "symlink: el directorio externo desapareció"
[ -L "$FH/$PREV" ] && ok "symlink: el enlace dentro del HOME no fue eliminado ni reemplazado" || bad "symlink: el enlace fue eliminado o reemplazado"
echo "----"
printf '%d pruebas, %d fallas sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
