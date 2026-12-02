#!/usr/bin/env bash
# test-fail2ban-redaccion.sh — paso 6 de auditoria-root-acceso.sh cuando falta fail2ban-client:
# debe verse como hallazgo de la auditoría (estado NO-INST., no FAIL), aclarar que no es un error
# del script y recomendar instalarlo; el paso termina bien. Sin root, sin sudo y sin tocar el host:
# se extrae la función paso_06_fail2ban y se corre con `have` simulado (fail2ban-client ausente)
# y la evidencia en un directorio temporal.
# Uso: ./tests/test-fail2ban-redaccion.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="${SCRIPT_BAJO_PRUEBA:-$AQUI/auditoria-root-acceso.sh}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

awk '/^paso_06_fail2ban\(\) \{/{f=1} f{print} f&&/^}/{exit}' "$S" >"$T/funcion.sh"
[ -s "$T/funcion.sh" ] && ok "se extrajo paso_06_fail2ban" || { bad "no se extrajo paso_06_fail2ban"; exit 1; }

mkdir -p "$T/evid"
cat >"$T/arnes.sh" <<EOF2
set -u; set -o pipefail
declare -A ESTADO
EVID="$T/evid"; HOST="host-ficticio"
have() { [ "\$1" != fail2ban-client ]; }   # fail2ban-client ausente
say()  { printf '%s\n' "\$*"; }
run()  { :; }
EOF2
cat "$T/funcion.sh" >>"$T/arnes.sh"
printf 'paso_06_fail2ban; echo "ESTADO6=${ESTADO[6]:-vacio}"\n' >>"$T/arnes.sh"

OUT="$(bash "$T/arnes.sh" 2>&1)"; RC=$?
R="$(cat "$T/evid/06-resumen.txt" 2>/dev/null)"
LINEA="$(printf '%s\n' "$R" | awk '/fail2ban instalado/')"

[ "$RC" -eq 0 ] && ok "el paso termina con exit 0" || bad "el paso termina con exit $RC"
printf '%s\n' "$OUT" | grep -qx 'ESTADO6=ok' && ok "ESTADO[6]=ok" || bad "ESTADO[6] no es ok"
printf '%s' "$R" | grep -q 'NO-INST\.' && ok "06-resumen.txt contiene NO-INST." || bad "06-resumen.txt sin NO-INST."
printf '%s' "$R" | grep -q 'no un error del script' && ok "06-resumen.txt dice 'no un error del script'" || bad "06-resumen.txt no aclara que no es error del script"
[ -n "$LINEA" ] && ! printf '%s' "$LINEA" | grep -q 'FAIL' && ok "la línea 'fail2ban instalado' no contiene FAIL" || bad "la línea 'fail2ban instalado' contiene FAIL o no existe: $LINEA"
printf '%s' "$LINEA" | grep -qi 'instalarlo' && ok "recomienda instalarlo" || bad "no recomienda instalarlo"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
