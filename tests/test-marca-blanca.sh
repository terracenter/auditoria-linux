#!/usr/bin/env bash
# test-marca-blanca.sh — el repo debe ser 100% marca blanca: nada personal, de una organización ni
# de una infraestructura concreta. Revisa los archivos versionados (git grep), sin vendor/.
#  1) Patrones genéricos (van en el repo): correos reales, rutas /home/<usuario>, referencias a un
#     vault, IPv4 que no sean de documentación (RFC 5737) ni de loopback.
#  2) Términos propios (NO van en el repo): archivo local con un término por línea, indicado en
#     la variable MARCA_TERMINOS_ARCHIVO. Sin la variable, esa parte se informa como omitida.
# Uso: ./tests/test-marca-blanca.sh   |   MARCA_TERMINOS_ARCHIVO=/ruta/terminos.txt ./tests/test-marca-blanca.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$AQUI" || exit 1
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

# Se excluyen vendor/ (código de terceros), este mismo test y test-sin-rutas-privadas.sh, que por
# su función tiene que nombrar los patrones que busca.
EXCL=(':(exclude)vendor' ':(exclude)tests/test-marca-blanca.sh' ':(exclude)tests/test-sin-rutas-privadas.sh')

# revisa <nombre> <regex extendida> [filtro-grep-v]
revisa() {
  local nombre="$1" re="$2" filtro="${3:-}" hits
  hits="$(git grep -nIE "$re" -- . "${EXCL[@]}" 2>/dev/null)"
  [ -n "$filtro" ] && hits="$(printf '%s\n' "$hits" | grep -vE "$filtro")"
  hits="$(printf '%s\n' "$hits" | sed '/^$/d')"
  if [ -z "$hits" ]; then ok "$nombre"
  else bad "$nombre"; printf '%s\n' "$hits" | head -15 | sed 's/^/      /'; fi
}

# 1) Genéricos
revisa "sin correos reales (solo example.*)" '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' '@example\.(com|org|net)'
revisa "sin rutas /home/<usuario> reales" '(^|[^A-Za-z0-9_$}"/])/home/[a-z][a-z0-9_-]*' '/home/(usuario|user|alice|bob)\b'
revisa "sin referencias a un vault personal" 'Obsidian|[Vv]ault/|02_Servidores'
revisa "sin IPv4 reales (solo RFC 5737 / loopback / 0.0.0.0)" '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' '\b(127\.0\.0\.[0-9]+|0\.0\.0\.0|192\.0\.2\.[0-9]+|198\.51\.100\.[0-9]+|203\.0\.113\.[0-9]+|255\.255\.255\.[0-9]+)\b'

# 2) Términos propios, desde un archivo fuera del repo
if [ -n "${MARCA_TERMINOS_ARCHIVO:-}" ] && [ -r "${MARCA_TERMINOS_ARCHIVO}" ]; then
  while IFS= read -r t; do
    case "$t" in ''|'#'*) continue ;; esac
    hits="$(git grep -nIiF -e "$t" -- . "${EXCL[@]}" 2>/dev/null | head -5)"
    if [ -z "$hits" ]; then ok "sin el término propio «$t»"
    else bad "término propio «$t» presente"; printf '%s\n' "$hits" | sed 's/^/      /'; fi
  done <"${MARCA_TERMINOS_ARCHIVO}"
else
  printf 'SKIP  términos propios (defina MARCA_TERMINOS_ARCHIVO con un término por línea)\n'
fi

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
