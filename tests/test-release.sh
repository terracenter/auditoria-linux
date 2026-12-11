#!/usr/bin/env bash
# test-release.sh — construcción de la release y verificación GPG de install.sh.
# Contrato que mide:
#  - scripts/construir-release.sh -o DIR -k LLAVE  deja auditoria-linux.tar.gz, SHA256SUMS y SHA256SUMS.asc
#  - install.sh verifica la firma de SHA256SUMS contra el fingerprint fijado en el propio script (FPR_FIJADO) y solo entonces el sha256
#    (las pruebas usan una copia con el fingerprint de la llave desechable; no hay variable de entorno que lo sustituya)
#  - falla (y no crea el destino) con: firma ausente, SHA256SUMS alterado, firma de otra llave,
#    llave pública que no coincide con el fingerprint fijado, fingerprint sin fijar, gpg ausente
#  - --sin-firma salta la verificación GPG con advertencia explícita, pero conserva el sha256
#  - install.sh no usa el llavero del usuario (HOME falso: no aparece ~/.gnupg)
# Llaves: desechables, sin passphrase, en GNUPGHOME temporales borrados al salir. Nunca claves reales.
# Sin red ni root: la release se sirve desde una carpeta local (file://). Uso: ./tests/test-release.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ORIG="$AQUI/install.sh"
CONSTRUIR="$AQUI/scripts/construir-release.sh"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

command -v gpg >/dev/null 2>&1 || { echo "falta gpg para correr esta prueba"; exit 2; }
W="$(mktemp -d)"; GA="$(mktemp -d /tmp/relgpgA.XXXXXX)"; GB="$(mktemp -d /tmp/relgpgB.XXXXXX)"
trap 'for g in "$GA" "$GB"; do GNUPGHOME="$g" gpgconf --kill gpg-agent >/dev/null 2>&1; done; rm -rf "$W" "$GA" "$GB"' EXIT
chmod 700 "$GA" "$GB"
for g in "$GA" "$GB"; do
  GNUPGHOME="$g" gpg --batch --quiet --passphrase '' --quick-generate-key "release-prueba <rel@invalid>" ed25519 sign never >/dev/null 2>&1 \
    || { echo "no pude generar la llave desechable"; exit 2; }
done
fpr() { GNUPGHOME="$1" gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}'; }
FA="$(fpr "$GA")"; FB="$(fpr "$GB")"
[ -n "$FA" ] && [ -n "$FB" ] && [ "$FA" != "$FB" ] || { echo "fingerprints inválidos"; exit 2; }
GNUPGHOME="$GA" gpg --batch --armor --export "$FA" >"$W/pubA.asc"
GNUPGHOME="$GB" gpg --batch --armor --export "$FB" >"$W/pubB.asc"

# --- 1. construir-release.sh --------------------------------------------------
REL="$W/rel"; mkdir -p "$REL"
if [ -x "$CONSTRUIR" ] && GNUPGHOME="$GA" bash "$CONSTRUIR" -o "$REL/latest/download" -k "$FA" >"$W/build.out" 2>&1; then
  ok "construir-release.sh termina con éxito"
else
  bad "construir-release.sh termina con éxito"; sed 's/^/    /' "$W/build.out" 2>/dev/null
  printf '\n%d pruebas, %d fallos (sin release no se puede seguir)\n' "$N" "$FAIL"; exit 1
fi
D0="$REL/latest/download"
for f in auditoria-linux.tar.gz SHA256SUMS SHA256SUMS.asc; do check "la release trae $f" "[ -s '$D0/$f' ]"; done
check "SHA256SUMS valida el paquete" "(cd '$D0' && sha256sum -c SHA256SUMS >/dev/null 2>&1)"
check "el paquete trae VERSION en su carpeta raíz" "tar -tzf '$D0/auditoria-linux.tar.gz' 2>/dev/null | awk -F/ 'NF==2 && \$2==\"VERSION\" {f=1} END{exit !f}'"
check "el paquete no trae tests/ de otros ni .git" "! tar -tzf '$D0/auditoria-linux.tar.gz' 2>/dev/null | awk '/\\.git(\\/|\$)/ {f=1} END{exit !f}'"
check "la firma verifica con la llave pública" "GNUPGHOME='$GB' gpg --batch --import '$W/pubA.asc' >/dev/null 2>&1 && GNUPGHOME='$GB' gpg --batch --verify '$D0/SHA256SUMS.asc' '$D0/SHA256SUMS' >/dev/null 2>&1"
GNUPGHOME="$GB" gpg --batch --yes --delete-keys "$FA" >/dev/null 2>&1   # GB vuelve a tener solo su llave

mkdir -p "$REL/download/v9.9.9"; cp "$D0"/* "$REL/download/v9.9.9/"
export AUDITORIA_BASE_URL="file://$REL"
export AUDITORIA_PUBKEY_URL="file://$W/pubA.asc"
# Copia de install.sh con el fingerprint de la llave desechable fijado (el original queda intacto)
INST="$W/install-fijado.sh"
sed "s/^FPR_FIJADO=\".*\"/FPR_FIJADO=\"$FA\"/" "$ORIG" >"$INST"
HF="$W/home"; mkdir -p "$HF"; export HOME="$HF"   # HOME falso: no debe aparecer ~/.gnupg

# --- 2. instalación correcta --------------------------------------------------
D="$W/ok"
if bash "$INST" -d "$D" >"$W/out" 2>&1 && [ -f "$D/VERSION" ]; then ok "instala con firma válida"; else bad "instala con firma válida"; sed 's/^/    /' "$W/out"; fi
check "informa la firma verificada con el fingerprint" "grep -q 'Firma verificada' '$W/out' && grep -q '$FA' '$W/out'"
check "no usa ni crea el llavero del usuario (~/.gnupg)" "[ ! -e '$HF/.gnupg' ]"
if bash "$INST" -d "$W/ver" -v v9.9.9 >/dev/null 2>&1 && [ -f "$W/ver/VERSION" ]; then ok "instala una versión fija con firma válida"; else bad "instala una versión fija con firma válida"; fi

# helper: debe fallar y no crear el destino
# Mide el motivo, no solo el fallo: un rechazo por otra causa sería un falso verde.
debe_fallar() { # $1=descripción  $2=carpeta destino  $3=mensaje esperado (regex)  resto=args extra de install.sh
  local desc="$1" dest="$2" msg="$3"; shift 3
  if bash "$INST" -d "$dest" "$@" >"$W/out" 2>&1; then bad "$desc"; else ok "$desc"; fi
  check "$desc: falla por el motivo correcto ($msg)" "grep -Eq '$msg' '$W/out'"
  check "$desc: no crea el destino" "[ ! -e '$dest' ]"
}

# --- 3. firma ausente ---------------------------------------------------------
mv "$D0/SHA256SUMS.asc" "$W/asc.bak"
debe_fallar "rechaza release sin SHA256SUMS.asc" "$W/sin-asc" "no pude descargar SHA256SUMS.asc"
mv "$W/asc.bak" "$D0/SHA256SUMS.asc"

# --- 4. SHA256SUMS alterado después de firmar (el atacante recalcula el sha256 del paquete alterado)
cp "$D0/auditoria-linux.tar.gz" "$W/tar.bak"; cp "$D0/SHA256SUMS" "$W/sums.bak"
printf 'basura' >>"$D0/auditoria-linux.tar.gz"
( cd "$D0" && sha256sum auditoria-linux.tar.gz >SHA256SUMS )
debe_fallar "rechaza paquete alterado con SHA256SUMS recalculado (firma no coincide)" "$W/alterado" "firma de SHA256SUMS no es válida"
cp "$W/tar.bak" "$D0/auditoria-linux.tar.gz"; cp "$W/sums.bak" "$D0/SHA256SUMS"

# --- 5. firma hecha por otra llave --------------------------------------------
cp "$D0/SHA256SUMS.asc" "$W/asc.bak"
GNUPGHOME="$GB" gpg --batch --yes --armor --detach-sign -u "$FB" -o "$D0/SHA256SUMS.asc" "$D0/SHA256SUMS" >/dev/null 2>&1
debe_fallar "rechaza firma de una llave distinta a la fijada" "$W/otra-firma" "no fue hecha por la llave fijada"
cp "$W/asc.bak" "$D0/SHA256SUMS.asc"

# --- 6. llave pública servida no coincide con el fingerprint fijado -----------
AUDITORIA_PUBKEY_URL="file://$W/pubB.asc" debe_fallar "rechaza llave pública que no coincide con el fingerprint fijado" "$W/otra-llave" "no coincide con el fingerprint fijado"

# --- 7. fingerprint sin fijar --------------------------------------------------
# Se usa el instalador original (sin fingerprint). AUDITORIA_FPR en el entorno NO debe servir para fijarlo.
INST_PIN="$INST"; INST="$ORIG"
AUDITORIA_FPR="$FA" debe_fallar "rechaza si el fingerprint no está fijado (el entorno no lo sustituye)" "$W/sin-fpr" "fingerprint no está fijado"
INST="$INST_PIN"

# --- 8. gpg ausente ------------------------------------------------------------
AUDITORIA_GPG="gpg-no-existe-$$" debe_fallar "rechaza si gpg no está instalado" "$W/sin-gpg" "falta gpg.*--sin-firma"

# --- 9. --sin-firma: advertencia explícita y conserva el sha256 ---------------
D="$W/sf"
if AUDITORIA_GPG="gpg-no-existe-$$" bash "$INST" -d "$D" --sin-firma >"$W/out" 2>&1 && [ -f "$D/VERSION" ]; then ok "--sin-firma instala sin gpg"; else bad "--sin-firma instala sin gpg"; sed 's/^/    /' "$W/out"; fi
check "--sin-firma advierte en voz alta que NO verificó la firma" "grep -q 'ADVERTENCIA' '$W/out' && grep -qi 'sin verificar' '$W/out'"
printf 'basura' >>"$D0/auditoria-linux.tar.gz"
debe_fallar "--sin-firma sigue exigiendo el sha256 correcto" "$W/sf-alt" "SHA256 no coincide" --sin-firma
cp "$W/tar.bak" "$D0/auditoria-linux.tar.gz"

# --- 10. destino con contenido sigue rechazándose ----------------------------
mkdir -p "$W/lleno"; : >"$W/lleno/x"
if bash "$INST" -d "$W/lleno" >/dev/null 2>&1; then bad "rechaza destino con contenido"; else ok "rechaza destino con contenido"; fi

# --- 11. contrato del workflow: install.sh se publica como asset del release --------
# El encabezado de install.sh documenta releases/latest/download/install.sh; sin el asset daría 404.
WF="$AQUI/.github/workflows/release.yml"
check "release.yml adjunta install.sh al release" \
  "awk '/gh release create/{r=1} r && /install\\.sh/{f=1} END{exit !f}' '$WF'"

# --- 12. endurecimiento de install.sh -----------------------------------------------
# -h debe imprimir uso aunque el script llegue por stdin (curl | bash): $0 no es el archivo
bash -s -- -h <"$ORIG" >"$W/uso" 2>&1
check "-h imprime el uso también por stdin (curl | bash)" "grep -q -- '--sin-firma' '$W/uso'"
check "curl solo usa https salvo espejo/prueba explícito (--proto)" "grep -q -- \"--proto '=https'\" '$ORIG' && ! grep -Eq '^[[:space:]]*curl -' '$ORIG'"
check "el encabezado ya no documenta AUDITORIA_FPR" "! grep -q AUDITORIA_FPR '$ORIG'"

printf '\n%d pruebas, %d fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
