#!/usr/bin/env bash
# test-h2b-con-tty.sh — con TTY real (pty vía script(1)) y evidencia previa en el HOME: el script avisa y NO borra.
# QA independiente (Mandato 21). Sin sudo ni HOME real: HOME falso en el scratchpad; shims en PATH cruzan la
# comprobación de root (id -u => 0, stat %U => root); la auditoría posterior se corta por timeout.
# Uso: ./tests/test-h2b-con-tty.sh [DIR_CON_LOS_SCRIPTS]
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
command -v script >/dev/null || { echo "falta script(1)"; exit 2; }

FH="$T/home"; HN="$(hostname 2>/dev/null || echo unknown)"
PREV="auditoria-$HN-2026-01-01-000000Z"
mkdir -p "$FH/$PREV/logs"
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }
printf 'evidencia-uno\n' >"$FH/$PREV/logs/a.log"
printf 'evidencia-dos\n' >"$FH/$PREV/MANIFEST.txt"
hashes() { ( cd "$FH" 2>/dev/null && sha256sum "$PREV/logs/a.log" "$PREV/MANIFEST.txt" 2>/dev/null ); }

antes="$(hashes)"
# stdin del pty: espera, acepta el aviso con "si"; luego queda abierto hasta el timeout
( sleep 2; echo si; sleep 40 ) | ( cd "$FH" && env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 25 \
  script -qec "unshare -Ur bash $HOSTS -o $FH/salida-nueva --skip-lynis --sin-internet --no-send" /dev/null >"$T/out" 2>&1 )
RC=$?
despues="$(hashes)"
printf 'INFO  con TTY: rc=%s archivos previos antes=%s después=%s\n' "$RC" "$(printf '%s\n' "$antes" | grep -c .)" "$(printf '%s\n' "$despues" | grep -c .)"

grep -q 'Escriba si para aceptar' "$T/out" && ok "TTY real: el script mostró el prompt interactivo de aceptación" \
  || bad "TTY real: prompt interactivo ausente (la prueba no simuló TTY)" "$(head -5 "$T/out")"
grep -q 'Out dir:' "$T/out" && ok "con TTY: llegó al punto posterior al aviso/limpieza" \
  || bad "con TTY: no llegó a 'Out dir:'" "$(tail -5 "$T/out")"
grep -q 'Conservando evidencia previa' "$T/out" && ok "con TTY: avisa 'Conservando evidencia previa'" \
  || bad "con TTY: no avisó que conserva la evidencia" "$(grep -E 'Limpiada|Borrando|Conservando' "$T/out" | head -3)"
if [ -n "$antes" ] && [ "$antes" = "$despues" ]; then ok "con TTY: evidencia previa intacta (hash igual)"
else bad "con TTY: evidencia previa intacta (hash igual)" "antes=$(printf '%s\n' "$antes" | grep -c .) después=$(printf '%s\n' "$despues" | grep -c .)"; fi
echo "----"
printf '%d pruebas, %d fallas sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
