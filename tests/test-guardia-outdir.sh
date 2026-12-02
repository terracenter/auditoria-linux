#!/usr/bin/env bash
# test-guardia-outdir.sh — la guardia de -o/--output-dir de auditoria-host-linux.sh y el Lynis
# vendorizado. No requiere root ni red: la guardia corre ANTES del chequeo de root, y las
# pruebas de Lynis cargan solo las funciones del script.
# Uso: ./tests/test-guardia-outdir.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$AQUI/auditoria-host-linux.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
FH="$T/home/usuario"; mkdir -p "$FH" "$T/lleno" "$T/vacio"; echo x >"$T/lleno/dato"; echo x >"$T/archivo"
# Corre el script con HOME falso, SIN sudo; devuelve la salida (rc en $RC).
corre() { SUDO_USER= USER=usuario HOME="$FH" bash "$S" --no-send -y "$@" 2>&1; }
tiene() { printf '%s' "$1" | awk -v p="$2" 'index($0,p){f=1} END{exit !f}'; }
rechaza() { local d="$1"; shift; local out rc; out="$(corre "$@")"; rc=$?
  if [ "$rc" -eq 2 ] && tiene "$out" 'rechazado'; then ok "$d"; else bad "$d (rc=$rc)"; fi; }
acepta() { local d="$1"; shift; local out; out="$(corre "$@")"
  if tiene "$out" 'Debe ejecutarse como root' && ! tiene "$out" 'rechazado'; then ok "$d"; else bad "$d"; fi; }
rechaza "-o = HOME falso"                 -o "$FH"
rechaza "-o = HOME con barra final"       -o "$FH/"
rechaza "-o = HOME con ruta relativa/.."  -o "$FH/../usuario"
rechaza "-o = /"                          -o /
rechaza "-o = ancestro del HOME"          -o "$T/home"
rechaza "-o = ruta de primer nivel /tmp"  -o /tmp
rechaza "-o = carpeta con contenido"      -o "$T/lleno"
rechaza "-o = archivo existente"          -o "$T/archivo"
acepta  "-o = carpeta nueva"              -o "$T/nueva-auditoria"
acepta  "-o = carpeta existente vacía"    -o "$T/vacio"
acepta  "sin -o (default en HOME)"
[ -f "$T/lleno/dato" ] && ok "carpeta rechazada no se tocó" || bad "carpeta rechazada se tocó"

# --- Lynis: solo las funciones del script ---
F="$T/fn.sh"; { echo 'warn(){ :; }; log(){ :; }'; awk '/^lynis_distro_antigua\(\)/,/^}/' "$S"; } >"$F"
d() { ( DISTRO_ID="$1" DISTRO_VER="$2"; . "$F"; lynis_distro_antigua ); }
for c in "ubuntu 20.04" "ubuntu 22.04" "debian 11" "centos 7"; do set -- $c; d "$1" "$2" && ok "distro vieja: $c" || bad "distro vieja: $c"; done
for c in "ubuntu 24.04" "debian 12" "debian 13" "fedora 40" "ubuntu unknown"; do set -- $c; d "$1" "$2" && bad "distro NO vieja: $c" || ok "distro NO vieja: $c"; done

# --- Recomendaciones: reúne omisiones y WARN de Fase 0 ---
RF="$T/rec.sh"; awk '/^recomendaciones_reunir\(\)/,/^}/' "$S" >"$RF"
rec() { ( RECS=(); OUT_DIR="$T/nada"; . "$RF"; "$@"; recomendaciones_reunir; printf '%s\n' "${RECS[@]}" ); }
r1="$( SKIP_LYNIS=0 LYNIS_OK=0 CHECKLIST_SUMMARY='check_id\testado\tcategoria\tdescripcion\nC4-ANTIRECON\tWARN\tURGENTE\tanti-recon ausente\nC1-BAREMETAL\tWARN\tINFO\tes VM\nC2\tOK\tCRITICO\tfw\n' rec true )"
tiene "$r1" 'Lynis NO se ejecutó' && ok "recs: avisa Lynis no ejecutado" || bad "recs: avisa Lynis no ejecutado"
tiene "$r1" 'C4-ANTIRECON' && ok "recs: incluye WARN de Fase 0" || bad "recs: incluye WARN de Fase 0"
! tiene "$r1" 'C1-BAREMETAL' && ! tiene "$r1" '[C2]' && ok "recs: omite INFO y OK" || bad "recs: omite INFO y OK"
r2="$( SKIP_LYNIS=0 LYNIS_OK=1 CHECKLIST_SUMMARY='check_id\testado\tcategoria\tdescripcion\nC2\tOK\tCRITICO\tfw\n' rec true )"
[ -z "$r2" ] && ok "recs: vacío si todo OK" || bad "recs: vacío si todo OK"

if [ -f "$AQUI/vendor/lynis/lynis-3.1.7.tar.gz" ] && command -v gpg >/dev/null 2>&1; then
  P="$T/pv.sh"; { echo 'warn(){ :; }; log(){ :; }'
    awk '/^LYNIS_DIR=""/,/^lynis_version\(\)/' "$S" | sed '$d'
    printf 'lynis_version() { lynis_run show version 2>/dev/null | head -1; }\n'
    sed -n '/^LY_TGZ=/,/^LY_FPR=/p' "$S"; awk '/^lynis_preparar_vendorizado\(\)/,/^}/' "$S"; echo 'LYNIS_TMP=""'; } >"$P"
  r="$( SCRIPT_DIR="$AQUI"; . "$P"; lynis_preparar_vendorizado && lynis_version; rm -rf "$LYNIS_TMP" )"
  tiene "$r" '3.1.7' && ok "vendor: verifica y ejecuta Lynis 3.1.7" || bad "vendor: verifica y ejecuta Lynis 3.1.7 ($r)"
  mkdir -p "$T/av/vendor/lynis"; cp "$AQUI"/vendor/lynis/* "$T/av/vendor/lynis/"; echo x >>"$T/av/vendor/lynis/lynis-3.1.7.tar.gz"
  ( SCRIPT_DIR="$T/av"; . "$P"; lynis_preparar_vendorizado ) && bad "vendor: tarball alterado se aceptó" || ok "vendor: tarball alterado se rechaza"
else
  printf 'SKIP  vendor (falta tarball o gpg)\n'
fi
printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"; [ "$FAIL" -eq 0 ]
