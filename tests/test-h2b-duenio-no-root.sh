#!/usr/bin/env bash
# test-h2b-duenio-no-root.sh — evidencia previa que pertenece a otro usuario (ni root ni quien corre): no debe borrarse.
# QA independiente (Mandato 21). LÍMITE: sin sudo no se puede hacer chown real a otro uid; el dueño se SIMULA con un
# stat falso montado con bind mount sobre /usr/bin/stat dentro de `unshare -Urm` (%U => otrousuario / nobody); el
# PATH del script es fijo, así que un shim en PATH ya no sirve. Además se prueba el dueño real (el usuario que corre:
# en el userns sus archivos figuran como root, que el script trata como propios). Sin sudo ni HOME real; root = $EUID 0
# real por userns; la auditoría posterior se corta por timeout.
# Uso: ./tests/test-h2b-duenio-no-root.sh [DIR_CON_LOS_SCRIPTS]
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

FH="$T/home"; SH="$T/shim"; HN="$(hostname 2>/dev/null || echo unknown)"; REAL_STAT="$(command -v stat)"
PREV="auditoria-$HN-2026-01-01-000000Z"
mkdir -p "$FH" "$SH"
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }
cp "$REAL_STAT" "$SH/stat.real"
# stat %U devuelve $QA_OWNER (el dueño simulado); el resto va al stat real copiado
printf '#!/bin/bash\ncase "$*" in *%%U*) echo "$QA_OWNER"; exit 0;; esac\nexec %s "$@"\n' "$SH/stat.real" >"$SH/stat"
chmod +x "$SH/stat" "$SH/stat.real"
siembra() { rm -rf "$FH"; mkdir -p "$FH/$PREV/logs"
  printf 'evidencia-uno\n' >"$FH/$PREV/logs/a.log"; printf 'evidencia-dos\n' >"$FH/$PREV/MANIFEST.txt"; }
hashes() { ( cd "$FH" 2>/dev/null && sha256sum "$PREV/logs/a.log" "$PREV/MANIFEST.txt" 2>/dev/null ); }

corre() { # $1 = etiqueta ; $2 = dueño que reportará stat %U
  siembra; local a; a="$(hashes)"
  ( cd "$FH" && env -u SUDO_USER QA_OWNER="$2" USER=qa-noexiste HOME="$FH" timeout 25 setsid -w unshare -Urm bash -c 'mount --bind "$1" /usr/bin/stat && shift && exec bash "$@"' _ "$SH/stat" "$HOSTS" -o "$FH/salida-nueva" --skip-lynis --sin-internet -y </dev/null >"$T/out" 2>"$T/err" )
  local rc=$?
  printf 'INFO  %s (dueño reportado=%s): rc=%s\n' "$1" "$2" "$rc"
  grep -q 'Out dir:' "$T/out" || { bad "$1: no llegó al punto posterior a la limpieza" "rc=$rc $(head -3 "$T/err")"; return; }
  if [ -n "$a" ] && [ "$a" = "$(hashes)" ]; then ok "$1: evidencia previa intacta (hash igual)"
  else bad "$1: evidencia previa intacta (hash igual)" "$(grep -E 'Limpiada|Borrando|Conservando' "$T/out" | head -3)"; fi
}
corre "dueño simulado otro usuario" "otrousuario"
corre "dueño simulado nobody" "nobody"
corre "dueño real (usuario que corre)" "$(id -un)"
echo "----"
printf '%d pruebas, %d fallas sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
