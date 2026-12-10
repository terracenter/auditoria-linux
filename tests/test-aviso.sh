#!/usr/bin/env bash
# test-aviso.sh — el aviso de responsabilidad: se muestra al iniciar (los dos scripts), pide
# aceptación salvo con -y (que lo muestra y lo da por aceptado), no deja seguir sin terminal
# ni -y, y queda en la primera página del informe. No requiere root ni red.
# Uso: ./tests/test-aviso.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOSTSH="$AQUI/auditoria-host-linux.sh"
ROOTSH="$AQUI/auditoria-root-acceso.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()   { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad()  { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

FRASE='Aviso de responsabilidad'
CLAVE='Quien ejecuta la auditoría es el único responsable'
FH="$T/home/usuario"; mkdir -p "$FH"

# --- auditoria-host-linux.sh (sin root: el aviso va antes del chequeo de root) ---
corre_host() { SUDO_USER= USER=usuario HOME="$FH" setsid -w bash "$HOSTSH" --no-send "$@" </dev/null 2>&1; }
H1="$(corre_host -y -o "$T/h1")"
check "host: con -y muestra el aviso"           "printf '%s' \"\$H1\" | awk -v p='$CLAVE' 'index(\$0,p){f=1} END{exit !f}'"
check "host: con -y sigue (llega al chequeo de root)" "printf '%s' \"\$H1\" | awk 'index(\$0,\"Debe ejecutarse como root\"){f=1} END{exit !f}'"
H2="$(corre_host -o "$T/h2")"; RC2=$?
check "host: sin -y y sin terminal no sigue"    "[ $RC2 -ne 0 ] && ! printf '%s' \"\$H2\" | awk 'index(\$0,\"Debe ejecutarse como root\"){f=1} END{exit !f}'"
check "host: sin -y y sin terminal igual muestra el aviso" "printf '%s' \"\$H2\" | awk -v p='$FRASE' 'index(\$0,p){f=1} END{exit !f}'"
# primera página del informe: el resumen ejecutivo lleva el aviso
check "host: el RESUMEN-EJECUTIVO.md incluye el aviso" "awk '/RESUMEN-EJECUTIVO.md\" <<EOF/{a=1} a&&/AVISO_RESPONSABILIDAD/{f=1} a&&/^EOF\$/{exit} END{exit !f}' '$HOSTSH'"

# --- auditoria-root-acceso.sh ---
# root simulado con unshare -Ur ($EUID=0 real; el script ya no acepta un shim de id ni PATH heredado)
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }
corre_root() { env -u SUDO_USER setsid -w unshare -Ur bash "$ROOTSH" "$@" </dev/null 2>&1; }
R1="$(corre_root -y --all -o "$T/r1" )"
check "root-acceso: con -y muestra el aviso"    "printf '%s' \"\$R1\" | awk -v p='$CLAVE' 'index(\$0,p){f=1} END{exit !f}'"
check "root-acceso: con -y deja el aviso en 00-AVISO.txt" "awk -v p='$CLAVE' 'index(\$0,p){f=1} END{exit !f}' \"\$(ls '$T'/r1/auditoria-root-*/00-AVISO.txt 2>/dev/null | head -1)\" 2>/dev/null"
R2="$(corre_root -o "$T/r2")"; RC3=$?
check "root-acceso: sin -y y sin terminal no sigue" "[ $RC3 -ne 0 ] && [ -z \"\$(ls '$T/r2' 2>/dev/null)\" ]"
check "root-acceso: sin -y igual muestra el aviso"  "printf '%s' \"\$R2\" | awk -v p='$FRASE' 'index(\$0,p){f=1} END{exit !f}'"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
