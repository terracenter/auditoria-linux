#!/usr/bin/env bash
# test-instalador-gpg.sh — regresiones de la revisión QA sobre install.sh (verificación GPG y extracción).
# Contrato que mide:
#  - una firma válida de la llave fijada instala (control: sin él, los rechazos podrían ser falsos verdes)
#  - firma de una llave EXPIRADA o REVOCADA se rechaza aunque gpg emita VALIDSIG con el fingerprint correcto
# Llaves: desechables, sin passphrase, en GNUPGHOME temporales borrados al salir. Nunca claves reales.
# Sin red ni root: la release se sirve desde una carpeta local (file://). Uso: ./tests/test-instalador-gpg.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

command -v gpg >/dev/null 2>&1 || { echo "falta gpg para correr esta prueba"; exit 2; }
W="$(mktemp -d)"; chmod 700 "$W"
trap 'for g in "$W"/g*; do GNUPGHOME="$g" gpgconf --kill gpg-agent >/dev/null 2>&1; done; rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME"   # HOME falso: nunca el llavero real

fpr() { GNUPGHOME="$1" gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}'; }

# Paquete mínimo y válido
SRC="$W/src"; mkdir -p "$SRC/auditoria-linux-1.0.0"; printf '1.0.0\n' >"$SRC/auditoria-linux-1.0.0/VERSION"
tar -czf "$W/ok.tgz" -C "$SRC" auditoria-linux-1.0.0

# nueva_release DIR PAQUETE  -> carpeta de release con ese paquete y su SHA256SUMS (sin firmar)
nueva_release() {
  mkdir -p "$1/latest/download"; cp "$2" "$1/latest/download/auditoria-linux.tar.gz"
  (cd "$1/latest/download" && sha256sum auditoria-linux.tar.gz >SHA256SUMS)
}
# firmar GNUPGHOME FPR DIR [faketime]
firmar() {
  local t=(); [ -n "${4:-}" ] && t=(--faked-system-time "$4")
  GNUPGHOME="$1" gpg --batch --yes "${t[@]}" --armor --detach-sign -u "$2" \
    -o "$3/latest/download/SHA256SUMS.asc" "$3/latest/download/SHA256SUMS" >/dev/null 2>&1
}
# copia de install.sh con el fingerprint fijado (el original queda intacto)
fijar() { sed "s/^FPR_FIJADO=\".*\"/FPR_FIJADO=\"$1\"/" "$AQUI/install.sh" >"$W/inst-$1.sh"; printf '%s' "$W/inst-$1.sh"; }
# instalar INST DIR_RELEASE PUBKEY DEST -> corre install.sh; salida en $W/out
instalar() {
  AUDITORIA_BASE_URL="file://$2" AUDITORIA_PUBKEY_URL="file://$3" bash "$1" -d "$4" >"$W/out" 2>&1
}

# --- 1. control: llave vigente instala ---------------------------------------------
mkdir -m 700 "$W/gA"
GNUPGHOME="$W/gA" gpg --batch --quiet --passphrase '' --quick-generate-key "qa-vigente <a@invalid>" ed25519 cert,sign never >/dev/null 2>&1
FA="$(fpr "$W/gA")"; [ -n "$FA" ] || { echo "no pude generar la llave desechable"; exit 2; }
GNUPGHOME="$W/gA" gpg --batch --armor --export "$FA" >"$W/pubA.asc"
nueva_release "$W/relA" "$W/ok.tgz"; firmar "$W/gA" "$FA" "$W/relA"
IA="$(fijar "$FA")"
if instalar "$IA" "$W/relA" "$W/pubA.asc" "$W/destA" && [ -f "$W/destA/VERSION" ]; then ok "control: firma de llave vigente instala"; else bad "control: firma de llave vigente instala"; sed 's/^/    /' "$W/out"; fi

# --- 2. llave EXPIRADA: gpg dice EXPKEYSIG + VALIDSIG ------------------------------
mkdir -m 700 "$W/gE"
GNUPGHOME="$W/gE" gpg --batch --quiet --passphrase '' --faked-system-time 20190101T000000 --quick-generate-key "qa-expirada <e@invalid>" ed25519 cert,sign 1d >/dev/null 2>&1
FE="$(fpr "$W/gE")"; [ -n "$FE" ] || { echo "no pude generar la llave expirada"; exit 2; }
GNUPGHOME="$W/gE" gpg --batch --armor --export "$FE" >"$W/pubE.asc"
nueva_release "$W/relE" "$W/ok.tgz"; firmar "$W/gE" "$FE" "$W/relE" 20190101T120000
mkdir -m 700 "$W/gV1"; GNUPGHOME="$W/gV1" gpg --batch --quiet --import "$W/pubE.asc" 2>/dev/null
check "premisa: gpg reporta EXPKEYSIG y VALIDSIG para la llave expirada" \
  "GNUPGHOME='$W/gV1' gpg --batch --status-fd 1 --verify '$W/relE/latest/download/SHA256SUMS.asc' '$W/relE/latest/download/SHA256SUMS' 2>/dev/null | awk '\$2==\"EXPKEYSIG\"{e=1} \$2==\"VALIDSIG\"{v=1} END{exit !(e&&v)}'"
IE="$(fijar "$FE")"
if instalar "$IE" "$W/relE" "$W/pubE.asc" "$W/destE"; then bad "rechaza firma de llave expirada"; else ok "rechaza firma de llave expirada"; fi
check "llave expirada: no crea el destino" "[ ! -e '$W/destE' ]"
check "llave expirada: falla por el motivo correcto" "grep -Eq 'expirad|revocad|no es válida' '$W/out'"

# --- 3. llave REVOCADA: gpg dice REVKEYSIG + VALIDSIG ------------------------------
mkdir -m 700 "$W/gR"
GNUPGHOME="$W/gR" gpg --batch --quiet --passphrase '' --quick-generate-key "qa-revocada <r@invalid>" ed25519 cert,sign never >/dev/null 2>&1
FR="$(fpr "$W/gR")"; [ -n "$FR" ] || { echo "no pude generar la llave revocada"; exit 2; }
nueva_release "$W/relR" "$W/ok.tgz"; firmar "$W/gR" "$FR" "$W/relR"
# gpg 2.4 no trae --quick-revoke-key: se importa el certificado que gpg dejó al generar la llave
sed 's/^://' "$W/gR/openpgp-revocs.d/$FR.rev" | GNUPGHOME="$W/gR" gpg --batch --import >/dev/null 2>&1
GNUPGHOME="$W/gR" gpg --batch --armor --export "$FR" >"$W/pubR.asc"
check "premisa: la llave quedó revocada" "GNUPGHOME='$W/gR' gpg --batch --with-colons --list-keys '$FR' | awk -F: '\$1==\"pub\" && \$2==\"r\"{f=1} END{exit !f}'"
IR="$(fijar "$FR")"
if instalar "$IR" "$W/relR" "$W/pubR.asc" "$W/destR"; then bad "rechaza firma de llave revocada"; else ok "rechaza firma de llave revocada"; fi
check "llave revocada: no crea el destino" "[ ! -e '$W/destR' ]"
check "llave revocada: falla por el motivo correcto" "grep -Eq 'expirad|revocad|no es válida' '$W/out'"

# --- 4. paquetes firmados con entradas que no son archivos ni carpetas ---------------
# Firma válida de la llave fijada, pero el tar trae un nodo especial: se rechaza antes de extraer
# y no queda nada a medio crear en el destino.
tar_especial() {  # $1 = salida, $2 = CHRTYPE|FIFOTYPE
  python3 -I - "$1" "$2" <<'PY'
import sys, tarfile, io
out, kind = sys.argv[1], sys.argv[2]
with tarfile.open(out, "w:gz") as t:
    d = tarfile.TarInfo("auditoria-linux-1.0.0/VERSION"); b = b"1.0.0\n"; d.size = len(b)
    t.addfile(d, io.BytesIO(b))
    e = tarfile.TarInfo("auditoria-linux-1.0.0/nodo")
    e.type = getattr(tarfile, kind); e.mode = 0o644
    t.addfile(e)
PY
}
for tipo in CHRTYPE FIFOTYPE; do
  tar_especial "$W/esp-$tipo.tgz" "$tipo"
  nueva_release "$W/rel-$tipo" "$W/esp-$tipo.tgz"; firmar "$W/gA" "$FA" "$W/rel-$tipo"
  if instalar "$IA" "$W/rel-$tipo" "$W/pubA.asc" "$W/dest-$tipo"; then bad "rechaza paquete con entrada $tipo"; else ok "rechaza paquete con entrada $tipo"; fi
  check "entrada $tipo: no deja el destino a medio crear" "[ ! -e '$W/dest-$tipo' ]"
  check "entrada $tipo: el mensaje lo explica" "grep -q 'no son archivos ni carpetas' '$W/out'"
done

printf '\n%d pruebas, %d fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
