#!/usr/bin/env bash
# test-instalador.sh — install.sh (con --sin-firma: la firma GPG la mide test-release.sh) verifica SHA256 y rechaza paquetes alterados o inseguros.
# Sin red ni root: sirve una "release" falsa desde una carpeta local (file://). Uso: ./tests/test-instalador.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INST="$AQUI/install.sh"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
REL="$W/rel"; mkdir -p "$REL/latest/download" "$REL/download/v1.0.0"

mk_paquete() { # $1=carpeta de la release
  local src="$W/src"; rm -rf "$src"; mkdir -p "$src/auditoria-linux-1.0.0"
  printf '#!/bin/sh\necho hola\n' >"$src/auditoria-linux-1.0.0/auditoria-root-acceso.sh"
  tar -czf "$1/auditoria-linux.tar.gz" -C "$src" auditoria-linux-1.0.0
  (cd "$1" && sha256sum auditoria-linux.tar.gz >SHA256SUMS)
}
mk_paquete "$REL/latest/download"
cp "$REL/latest/download/"* "$REL/download/v1.0.0/"
export AUDITORIA_BASE_URL="file://$REL"

# 1. instalación correcta
D="$W/ok"
if bash "$INST" --sin-firma -d "$D" >"$W/out" 2>&1 && [ -f "$D/auditoria-root-acceso.sh" ]; then ok "instala y extrae sin la carpeta contenedora"; else bad "instala y extrae"; cat "$W/out"; fi
if awk '/SHA256 verificado/ {f=1} END {exit !f}' "$W/out"; then ok "informa el SHA256 verificado"; else bad "informa el SHA256 verificado"; fi

# 2. versión fija
D="$W/ver"
if bash "$INST" --sin-firma -d "$D" -v v1.0.0 >/dev/null 2>&1 && [ -f "$D/auditoria-root-acceso.sh" ]; then ok "instala una versión fija (-v)"; else bad "instala una versión fija (-v)"; fi

# 3. paquete alterado: no extrae nada
cp "$REL/latest/download/auditoria-linux.tar.gz" "$W/orig.tgz"
printf 'basura' >>"$REL/latest/download/auditoria-linux.tar.gz"
D="$W/alt"
if bash "$INST" --sin-firma -d "$D" >"$W/out" 2>&1; then bad "rechaza paquete alterado"; else ok "rechaza paquete alterado"; fi
if [ ! -e "$D" ]; then ok "con paquete alterado no crea el destino"; else bad "con paquete alterado no crea el destino"; fi
cp "$W/orig.tgz" "$REL/latest/download/auditoria-linux.tar.gz"

# 4. SHA256SUMS sin la línea del paquete
cp "$REL/latest/download/SHA256SUMS" "$W/sums.bak"
printf '%s  otro.tar.gz\n' "$(printf x | sha256sum | cut -d' ' -f1)" >"$REL/latest/download/SHA256SUMS"
if bash "$INST" --sin-firma -d "$W/sinlinea" >/dev/null 2>&1; then bad "rechaza SHA256SUMS sin la línea del paquete"; else ok "rechaza SHA256SUMS sin la línea del paquete"; fi
cp "$W/sums.bak" "$REL/latest/download/SHA256SUMS"

# 5. paquete con rutas fuera del destino ('..'), con SHA256 válido: se rechaza
S="$W/s2"; mkdir -p "$S/auditoria-linux-1.0.0"; : >"$S/auditoria-linux-1.0.0/a"
tar -czf "$REL/latest/download/auditoria-linux.tar.gz" --transform 's,^,../,' -C "$S" auditoria-linux-1.0.0 2>/dev/null
( cd "$REL/latest/download" && sha256sum auditoria-linux.tar.gz >SHA256SUMS )
if bash "$INST" --sin-firma -d "$W/trav" >/dev/null 2>&1; then bad "rechaza paquete con rutas '..'"; else ok "rechaza paquete con rutas '..'"; fi
if [ ! -e "$W/trav" ]; then ok "con rutas '..' no crea el destino"; else bad "con rutas '..' no crea el destino"; fi
cp "$W/orig.tgz" "$REL/latest/download/auditoria-linux.tar.gz"; cp "$W/sums.bak" "$REL/latest/download/SHA256SUMS"

# 6. destino con contenido
mkdir -p "$W/lleno"; : >"$W/lleno/x"
if bash "$INST" --sin-firma -d "$W/lleno" >/dev/null 2>&1; then bad "rechaza destino con contenido"; else ok "rechaza destino con contenido"; fi

# 7. versión inválida
if bash "$INST" --sin-firma -d "$W/v" -v 'a/../b' >/dev/null 2>&1; then bad "rechaza versión inválida"; else ok "rechaza versión inválida"; fi

# 8. release inexistente
if bash "$INST" --sin-firma -d "$W/nov" -v v9.9.9 >/dev/null 2>&1; then bad "falla si la release no existe"; else ok "falla si la release no existe"; fi

# 9. no deja temporales ni usa sudo
if awk '/sudo / && !/^#/ && !/printf/ { f=1 } END { exit !f }' "$INST"; then bad "no usa sudo"; else ok "no usa sudo"; fi
bash -n "$INST" && ok "bash -n sin errores" || bad "bash -n sin errores"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
