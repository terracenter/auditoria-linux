#!/usr/bin/env bash
# test-h5-firma-gpg.sh — H5 (revisión 12): el lanzador no firma; el .sha256 viaja del mismo host auditado.
# Decisión de diseño (opción A): tras traer el paquete, el lanzador lo FIRMA con GPG en el equipo
# del auditor (gpg --detach-sign -> NAME.asc) y verifica esa firma localmente.
# Invariantes que mide:
#  - con gpg y llave: queda NAME.asc, verifica contra el paquete y la firma se hizo en local (nunca en el host)
#  - un paquete alterado DESPUÉS de firmar falla la verificación (gpg --verify)
#  - sin gpg, o sin llave secreta: el lanzador lo dice y NO deja una firma ni lo presenta como firmado
#  - un paquete que no pasa el SHA256 no se firma
# Llave: desechable, en un GNUPGHOME temporal sin passphrase, borrada al salir. Nunca claves reales.
# Con una sola llave secreta en el llavero, gpg la elige solo: la prueba no depende de cómo se elija la llave.
# ssh/scp/sudo falsos (como test-lanzador.sh): no toca hosts. Uso: ./tests/test-h5-firma-gpg.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; G="$(mktemp -d /tmp/h5gpg.XXXXXX)"
trap 'GNUPGHOME="$G" gpgconf --kill gpg-agent >/dev/null 2>&1; rm -rf "$T" "$G"' EXIT
FAIL=0; N=0
ok()   { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad()  { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

command -v gpg >/dev/null 2>&1 || { echo "falta gpg para correr esta prueba"; exit 2; }
chmod 700 "$G"; mkdir -p "$T/gv"; chmod 700 "$T/gv"   # $T/gv: llavero vacío (caso sin llave)
GNUPGHOME="$G" gpg --batch --quiet --passphrase '' --quick-generate-key 'h5-prueba <h5@invalid>' default default never >/dev/null 2>&1 \
  || { echo "no pude generar la llave desechable"; exit 2; }

# --- entorno falso (igual que test-lanzador.sh) ------------------------------
mkdir -p "$T/fb" "$T/repo/vendor/lynis" "$T/home" "$T/dest"
cp "$AQUI/auditar-host.sh" "$T/repo/"; chmod +x "$T/repo/auditar-host.sh"
echo dummy >"$T/repo/vendor/lynis/lynis-3.1.7.tar.gz"
cat >"$T/repo/auditoria-root-acceso.sh" <<'STUB'
#!/usr/bin/env bash
out=""; while [ $# -gt 0 ]; do case "$1" in -o) shift; out="$1" ;; esac; shift; done
d="$out/auditoria-root-h1-20260101-000000"; mkdir -p "$d"
printf 'pasos_sin_ejecutar=ninguno\n' >"$d/MANIFEST.txt"
printf 'FREEIPA=no\nZABBIX_AGENT=activo\nGLPI_AGENT=no\n' >"$d/01-preflight.txt"
printf 'USUARIO alice [origen: cuenta-local]\nBANDERAS_ROJAS=0\n' >"$d/02-resumen.txt"
tar -C "$out" -czf "$out/auditoria-root-h1-20260101-000000.tar.gz" "$(basename "$d")"
( cd "$out" && sha256sum auditoria-root-h1-20260101-000000.tar.gz >auditoria-root-h1-20260101-000000.tar.gz.sha256 )
STUB
cat >"$T/fb/ssh" <<'EOF2'
#!/bin/bash
echo "ssh $*" >>"$FAKE_LOG"
[ "${FAKE_SSH_FAIL:-0}" = 1 ] && exit 255
while [ $# -gt 0 ]; do case "$1" in -o) shift 2;; -O|-MNf) exit 0;; -t|-q) shift;; *) break;; esac; done
shift
cd "$FAKEHOME" && HOME="$FAKEHOME" bash -c "$*"
EOF2
cat >"$T/fb/scp" <<'EOF2'
#!/bin/bash
echo "scp $*" >>"$FAKE_LOG"
args=(); while [ $# -gt 0 ]; do case "$1" in -o) shift 2;; -q|-r) shift;; *) args+=("$1"); shift;; esac; done
n=${#args[@]}; dest="${args[$((n-1))]}"
map() { case "$1" in *:*) echo "$FAKEHOME/${1#*:}";; *) echo "$1";; esac; }
d="$(map "$dest")"; mkdir -p "$d"
for ((i=0;i<n-1;i++)); do cp -r "$(map "${args[$i]}")" "$d/"; done
[ "${FAKE_E_NOASC:-0}" = 1 ] && case "$dest" in entrega@*) rm -f "$d"/*.asc;; esac
[ "${FAKE_E_BADASC:-0}" = 1 ] && case "$dest" in entrega@*) for a in "$d"/*.asc; do [ -f "$a" ] && echo basura >"$a"; done;; esac
[ "${FAKE_E_OTHERASC:-0}" = 1 ] && case "$dest" in entrega@*) for a in "$d"/*.asc; do [ -f "$a" ] && cp "$OTRO_ASC" "$a"; done;; esac
[ "${FAKE_E_SAMESZ:-0}" = 1 ] && case "$dest" in entrega@*) for a in "$d"/*.asc; do [ -f "$a" ] && { sz=$(stat -c %s "$a"); head -c "$sz" /dev/zero | tr "\\0" "A" >"$a"; }; done;; esac
if [ "${FAKE_CORRUPT:-0}" = 1 ]; then for f in "$d"/*.tar.gz; do [ -f "$f" ] && echo x >>"$f"; done; fi
exit 0
EOF2
cat >"$T/fb/sudo" <<'EOF2'
#!/bin/bash
SUDO_USER="$(/usr/bin/id -un)" exec "$@"
EOF2
chmod +x "$T/fb/"*

# PATH sin gpg: envoltorios (no symlinks) de las herramientas comunes, excluyendo gpg*
mkdir -p "$T/nogpg"; cp "$T/fb/"* "$T/nogpg/"
for c in bash sh env id cat cp mv rm rmdir mkdir ls head tail tr sed grep awk cut sort wc date dirname basename tar gzip sha256sum \
         mktemp chmod stat readlink sleep touch tee true false test printf find xargs uname hostname; do
  p="$(command -v "$c" 2>/dev/null)"; case "$p" in /*) printf '#!/bin/sh\nexec %s "$@"\n' "$p" >"$T/nogpg/$c"; chmod +x "$T/nogpg/$c";; esac
done

LANZ="$T/repo/auditar-host.sh"
# lanza $1=GNUPGHOME $2=PATH ; resto = variables extra. Salida en $T/out, log en $T/log
lanza() {
  local gh="$1" pth="$2"; shift 2
  : >"$T/log"; rm -rf "$T/home/auditoria" "$T/home/entrega" "$T/dest"/*
  env PATH="$pth" FAKEHOME="$T/home" FAKE_LOG="$T/log" GNUPGHOME="$gh" "$@" "$LANZ" -d "$T/dest" ${LARGS:-} u@192.0.2.9 </dev/null >"$T/out" 2>&1
}
PKG() { ls "$T/dest"/auditoria-root-*.tar.gz 2>/dev/null | head -1; }
NOFIRMADO='(paquete|resultado|entregado).*firmado|firma (verificada|correcta|v[aá]lida)'

# 1. con gpg y llave: firma local, .asc verifica
lanza "$G" "$T/fb:$PATH"; rc=$?; P="$(PKG)"
check "firma: exit 0 y RESULTADO: OK" "[ $rc -eq 0 ] && grep -q 'RESULTADO: OK' '$T/out'"
check "firma: queda el .asc junto al paquete" "[ -n '$P' ] && [ -s '$P.asc' ]"
check "firma: es separada y verifica contra el paquete (gpg --verify)" "[ -n '$P' ] && GNUPGHOME='$G' gpg --verify '$P.asc' '$P' >/dev/null 2>&1"
check "firma: se hizo en el equipo del auditor (ningún ssh/scp invoca gpg)" "! grep -qi gpg '$T/log'"
check "firma: el lanzador informa que la firma fue verificada" "grep -Eqi 'firma.*(verificad|correcta|v[aá]lida)|(verificad|v[aá]lid).*firma' '$T/out'"

check "firma: nombre y lugar fijos, auditorias/<paquete>.tar.gz.asc (en -d DEST)" "ls '$T/dest'/auditoria-root-*.tar.gz.asc >/dev/null 2>&1 && [ \"\$(ls '$T/dest' | wc -l)\" = 3 ]"

# 2. paquete alterado después de firmar: la verificación falla
if [ -n "$P" ]; then
  cp "$P" "$T/alterado.tar.gz"; echo x >>"$T/alterado.tar.gz"
  check "alterado tras firmar: gpg --verify falla con el .asc original" "[ -s '$P.asc' ] && ! GNUPGHOME='$G' gpg --verify '$P.asc' '$T/alterado.tar.gz' >/dev/null 2>&1"
else bad "alterado tras firmar: (sin paquete)"; fi

# 3. sin gpg en el equipo del auditor: lo dice y no deja firma ni la da por firmada
lanza "$G" "$T/nogpg"; rc=$?
check "sin gpg: RESULTADO: FALLO y exit != 0" "[ \$rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out'"
check "sin gpg: lo dice (menciona gpg o firma)" "grep -Eqi 'gpg|firma' '$T/out'"
check "sin gpg: no deja .asc" "! ls '$T/dest'/*.asc >/dev/null 2>&1"
check "sin gpg: no lo presenta como firmado" "! grep -Eqi '$NOFIRMADO' '$T/out'"

# 4. gpg presente pero sin llave secreta: lo dice y no deja firma
lanza "$T/gv" "$T/fb:$PATH"; rc=$?
check "sin llave: RESULTADO: FALLO y exit != 0" "[ \$rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out'"
check "sin llave: lo dice (menciona llave/clave/firma)" "grep -Eqi 'llave|clave|firma' '$T/out'"
check "sin llave: no deja .asc" "! ls '$T/dest'/*.asc >/dev/null 2>&1"
check "sin llave: no lo presenta como firmado" "! grep -Eqi '$NOFIRMADO' '$T/out'"

# 6. con -e: llegan los tres archivos al destino (paquete, .sha256 y .asc) y el .asc verifica allá
LARGS="-e entrega@host-ejemplo:entrega" lanza "$G" "$T/fb:$PATH"; rc=$?; unset LARGS
E="$(ls "$T/home/entrega"/auditoria-root-*.tar.gz 2>/dev/null | head -1)"
check "-e: llegan paquete, .sha256 y .asc al destino" "[ \$rc -eq 0 ] && [ -n '$E' ] && [ -s '$E.sha256' ] && [ -s '$E.asc' ]"
check "-e: el .asc entregado verifica contra el paquete entregado" "[ -n '$E' ] && GNUPGHOME='$G' gpg --verify '$E.asc' '$E' >/dev/null 2>&1"

# 7. -e a medias: el .asc no llega al destino (el paquete y el .sha256 sí): no puede darse por entregado
LARGS="-e entrega@host-ejemplo:entrega" lanza "$G" "$T/fb:$PATH" FAKE_E_NOASC=1; rc=$?; unset LARGS
check "-e sin .asc en destino: FALLO, exit != 0 y no dice Entregado y verificado" "[ \$rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out' && ! grep -q 'Entregado y verificado' '$T/out'"

# 8. -e: el .asc llega alterado/basura (no vacío): no puede darse por entregado
LARGS="-e entrega@host-ejemplo:entrega" lanza "$G" "$T/fb:$PATH" FAKE_E_BADASC=1; rc=$?; unset LARGS
check "-e con .asc basura en destino: FALLO, exit != 0 y no dice Entregado y verificado" "[ \$rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out' && ! grep -q 'Entregado y verificado' '$T/out'"

# 9. -e: el .asc llega con el MISMO tamaño pero otro contenido; y llega la firma válida de OTRO archivo
LARGS="-e entrega@host-ejemplo:entrega" lanza "$G" "$T/fb:$PATH" FAKE_E_SAMESZ=1; rc=$?; unset LARGS
check "-e con .asc de igual tamaño y distinto contenido: FALLO y no dice Entregado y verificado" "[ \$rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out' && ! grep -q 'Entregado y verificado' '$T/out'"
echo otro >"$T/otro"; GNUPGHOME="$G" gpg --batch --yes --detach-sign --armor -o "$T/otro.asc" "$T/otro" 2>/dev/null
LARGS="-e entrega@host-ejemplo:entrega" lanza "$G" "$T/fb:$PATH" FAKE_E_OTHERASC=1 OTRO_ASC="$T/otro.asc"; rc=$?; unset LARGS
check "-e con .asc válido pero de otro archivo: FALLO y no dice Entregado y verificado" "[ \$rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out' && ! grep -q 'Entregado y verificado' '$T/out'"

# 5. paquete que no pasa el SHA256: FALLO y no se firma
lanza "$G" "$T/fb:$PATH" FAKE_CORRUPT=1; rc=$?
check "sha256 malo: FALLO, exit != 0 y no se firma" "[ $rc -ne 0 ] && grep -q 'RESULTADO: FALLO' '$T/out' && ! ls '$T/dest'/*.asc >/dev/null 2>&1"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
