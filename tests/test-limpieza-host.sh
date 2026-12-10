#!/usr/bin/env bash
# test-limpieza-host.sh — auditoria-host-linux.sh es marca blanca y trae la recomendación de uso.
# Solo lee el script: sin root, sin red. Uso: ./tests/test-limpieza-host.sh
# Los nombres propios (organizaciones, sitios, hosts, normas por país, personas) NO van en el repo:
# se leen de un archivo local con un término por línea, indicado en MARCA_TERMINOS_ARCHIVO.
# Sin la variable, esa parte se informa como omitida.
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$AQUI/auditoria-host-linux.sh"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

sin() { # $1 = descripción, $2 = regex extendida (insensible a mayúsculas)
  local hits; hits="$(grep -nEi -- "$2" "$SCRIPT" | head -5)"
  if [ -z "$hits" ]; then ok "sin $1"; else bad "sin $1"; printf '%s\n' "$hits" | sed 's/^/      /'; fi
}

# Patrones genéricos (los corchetes evitan que este archivo se encuentre a sí mismo)
sin "rutas de un vault personal"                  'Obsid[i]an/'
sin "scp a un host corto de otra persona"         'scp .*[[:space:]]le:'
sin "servidor Zabbix de una organización"           'zabbix serve[r] [A-Z]'

# Términos propios, desde un archivo fuera del repo
if [ -n "${MARCA_TERMINOS_ARCHIVO:-}" ] && [ -r "${MARCA_TERMINOS_ARCHIVO}" ]; then
  while IFS= read -r t; do
    case "$t" in ''|'#'*) continue ;; esac
    hits="$(grep -nIiF -e "$t" "$SCRIPT" | head -5)"
    if [ -z "$hits" ]; then ok "sin el término propio «$t»"
    else bad "término propio «$t» presente"; printf '%s\n' "$hits" | sed 's/^/      /'; fi
  done <"${MARCA_TERMINOS_ARCHIVO}"
else
  printf 'SKIP  términos propios (defina MARCA_TERMINOS_ARCHIVO con un término por línea)\n'
fi

# La recomendación de uso va en el script
if grep -q 'Recomendación de uso' "$SCRIPT"; then ok "trae la Recomendación de uso"; else bad "trae la Recomendación de uso"; fi
if grep -q 'base de conocimiento' "$SCRIPT"; then ok "la recomendación nombra la base de conocimiento"; else bad "la recomendación nombra la base de conocimiento"; fi
if grep -q 'solo con quien esté autorizado' "$SCRIPT"; then ok "la recomendación advierte que el paquete es delicado"; else bad "la recomendación advierte que el paquete es delicado"; fi
# El destino de envío sigue siendo la opción --send-target
if grep -q -- '--send-target' "$SCRIPT"; then ok "conserva --send-target"; else bad "conserva --send-target"; fi
# El script sigue siendo bash válido
if bash -n "$SCRIPT"; then ok "bash -n sin errores"; else bad "bash -n sin errores"; fi

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
