#!/usr/bin/env bash
# test-sin-rutas-privadas.sh — el repo es público: ningún archivo versionado debe exponer el usuario
# del autor, rutas de su entorno ni IDs de sesión de un agente.
#  1) Patrones prohibidos en archivos versionados (git grep, texto, sin vendor/ ni este test).
#  2) Los tests con área de trabajo temporal deben obtenerla de `mktemp -d` (sin variable QA_SCRATCH
#     ni ruta absoluta fija) y limpiarla con trap.
# Uso: ./tests/test-sin-rutas-privadas.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$AQUI" || exit 1
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

EXCL=(':(exclude)vendor' ':(exclude)tests/test-sin-rutas-privadas.sh')

# revisa <nombre> <regex extendida>
revisa() {
  local nombre="$1" re="$2" hits
  hits="$(git grep -nIE "$re" -- . "${EXCL[@]}" 2>/dev/null | sed '/^$/d')"
  if [ -z "$hits" ]; then ok "$nombre"
  else
    bad "$nombre ($(printf '%s\n' "$hits" | wc -l) coincidencias en $(printf '%s\n' "$hits" | cut -d: -f1 | sort -u | wc -l) archivos)"
    printf '%s\n' "$hits" | cut -d: -f1 | sort -u | sed 's/^/      /'
  fi
}

# 1) Patrones prohibidos
revisa "sin ruta del home del autor" '/home/fre[d]dy'
revisa "sin ruta de proyecto del agente (-home-...)" '-home-fre[d]dy-'
revisa "sin claude-1000" 'claude-1000'
revisa "sin UUID de sesion en rutas /tmp/claude-*" '/tmp/claude-[^[:space:]]*[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'

# 2) Los 10 tests: mktemp -d, trap, sin SCR absoluto ni QA_SCRATCH con ruta fija
TESTS="qa-h6-manifest qa-h6-sellado test-h2-no-borrar-evidencias test-h2b-con-tty test-h2b-duenio-no-root test-h2b-symlink-externo test-h3-tar-sin-rc test-h4-rutas-por-entorno test-h4b-residuales test-h6-manifest"
for t in $TESTS; do
  f="tests/$t.sh"
  if [ ! -f "$f" ]; then bad "$t: no existe"; continue; fi
  if ! grep -q 'mktemp -d' "$f"; then bad "$t: no usa mktemp -d"; continue; fi
  if ! grep -qE "trap .*rm -rf" "$f"; then bad "$t: no limpia con trap"; continue; fi
  if grep -qE '^[[:space:]]*(export[[:space:]]+)?SCR=.*(/tmp|/home|/var|/root)' "$f"; then bad "$t: define SCR con ruta absoluta fija"; continue; fi
  if grep -q 'QA_SCRATCH' "$f"; then bad "$t: depende de QA_SCRATCH"; continue; fi
  ok "$t: ruta de trabajo desde mktemp -d con trap, sin QA_SCRATCH"
done

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
