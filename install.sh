#!/usr/bin/env bash
# install.sh — instala auditoria-linux verificando la firma GPG y el SHA256 del paquete antes de extraerlo.
# Uso:
#   curl -fsSL https://github.com/terracenter/auditoria-linux/releases/latest/download/install.sh | bash
#   curl -fsSL .../install.sh | bash -s -- -d /ruta/destino -v v0.15.0
# Opciones:
#   -d DIR        carpeta de instalación (por defecto ~/auditoria-linux; debe no existir o estar vacía)
#   -v TAG        versión a instalar (por defecto la última release)
#   --sin-firma   NO verifica la firma GPG (solo el SHA256). Úselo únicamente si no puede instalar gpg.
# Verificación: SHA256SUMS.asc (firma separada) se comprueba con la llave pública descargada, que debe
# tener exactamente el fingerprint fijado en este script. Después se comprueba el SHA256 del paquete.
# Variables (para pruebas o espejos): AUDITORIA_BASE_URL, AUDITORIA_PUBKEY_URL, AUDITORIA_GPG.
# El fingerprint de confianza va fijado dentro de este script: ninguna variable de entorno lo sustituye.
# No usa sudo, no toca su llavero (~/.gnupg), no ejecuta nada del paquete y no deja nada fuera de DIR.
# Si algo no coincide, no extrae nada y termina con error.
set -euo pipefail

REPO="terracenter/auditoria-linux"
BASE="${AUDITORIA_BASE_URL:-https://github.com/$REPO/releases}"
PAQUETE="auditoria-linux.tar.gz"
SUMAS="SHA256SUMS"
FIRMA="SHA256SUMS.asc"
# Fingerprint de la llave de firma de la release (40 hex). Vacío hasta que se genere y publique la llave:
# mientras esté vacío, la instalación con verificación GPG se rechaza (use --sin-firma bajo su riesgo).
FPR_FIJADO=""
GPG="${AUDITORIA_GPG:-gpg}"
DEST="$HOME/auditoria-linux"
VERSION="latest"
SIN_FIRMA=0

die() { printf 'FALLO: %s\n' "$*" >&2; exit 1; }
uso() {
  cat <<'EOF'
install.sh — instala auditoria-linux verificando la firma GPG y el SHA256 del paquete.
Uso: install.sh [-d DIR] [-v TAG] [--sin-firma] [-h]
  -d DIR        carpeta de instalación (por defecto ~/auditoria-linux; debe no existir o estar vacía)
  -v TAG        versión a instalar (por defecto la última release)
  --sin-firma   NO verifica la firma GPG (solo el SHA256). Úselo únicamente si no puede instalar gpg.
No usa sudo, no toca su llavero (~/.gnupg) y no deja nada fuera de DIR.
EOF
}
# Descargas solo por https; file:// únicamente si se indicó un espejo o URL de prueba de forma explícita
descargar() {
  if [ -n "${AUDITORIA_BASE_URL:-}${AUDITORIA_PUBKEY_URL:-}" ]; then
    command curl -fsSL --proto '=https,file' --proto-redir '=https,file' -o "$1" "$2"
  else
    command curl -fsSL --proto '=https' --proto-redir '=https' -o "$1" "$2"
  fi
}

# getopts no entiende opciones largas: se extrae --sin-firma antes
ARGS=()
for a in "$@"; do
  if [ "$a" = "--sin-firma" ]; then SIN_FIRMA=1; else ARGS+=("$a"); fi
done
set -- ${ARGS[@]+"${ARGS[@]}"}

while getopts "d:v:h" op; do
  case "$op" in
    d) DEST="$OPTARG" ;;
    v) VERSION="$OPTARG" ;;
    h) uso; exit 0 ;;
    *) die "opción inválida (use -d DIR, -v TAG o --sin-firma)" ;;
  esac
done

case "$VERSION" in
  latest) URL="$BASE/latest/download" ;;
  *[!A-Za-z0-9._-]*|"") die "versión inválida: $VERSION" ;;
  *) URL="$BASE/download/$VERSION" ;;
esac

for c in curl sha256sum tar mktemp awk; do
  command -v "$c" >/dev/null 2>&1 || die "falta el comando '$c'"
done

FPR=""
if [ "$SIN_FIRMA" -eq 0 ]; then
  command -v "$GPG" >/dev/null 2>&1 \
    || die "falta gpg para verificar la firma; instálelo o use --sin-firma (instala sin verificar la firma)"
  FPR="$(printf '%s' "$FPR_FIJADO" | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]')"
  [ -n "$FPR" ] || die "el fingerprint no está fijado en este instalador; no se puede verificar la firma (use --sin-firma bajo su riesgo)"
  printf '%s' "$FPR" | grep -Eq '^[0-9A-F]{40}$' || die "el fingerprint fijado no es válido (se esperan 40 hex): $FPR"
  PUBKEY_URL="${AUDITORIA_PUBKEY_URL:-https://keys.openpgp.org/vks/v1/by-fingerprint/$FPR}"
fi

if [ -e "$DEST" ]; then
  [ -d "$DEST" ] && [ ! -L "$DEST" ] || die "$DEST existe y no es una carpeta"
  [ -z "$(ls -A "$DEST")" ] || die "$DEST ya tiene contenido; elija otra carpeta con -d"
fi

TMP="$(mktemp -d)" || die "no puedo crear un directorio temporal"
G="$TMP/gnupg"
trap 'GNUPGHOME="$G" gpgconf --kill gpg-agent >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT

printf 'Descargando %s (%s)\n' "$PAQUETE" "$VERSION"
descargar "$TMP/$PAQUETE" "$URL/$PAQUETE" || die "no pude descargar $PAQUETE"
descargar "$TMP/$SUMAS" "$URL/$SUMAS" || die "no pude descargar $SUMAS"

if [ "$SIN_FIRMA" -eq 1 ]; then
  printf 'ADVERTENCIA: --sin-firma: la firma GPG de %s queda sin verificar; solo se comprueba el SHA256.\n' "$SUMAS" >&2
  printf '             Quien controle la descarga podría haber cambiado el paquete y su SHA256 a la vez.\n' >&2
else
  descargar "$TMP/$FIRMA" "$URL/$FIRMA" || die "no pude descargar $FIRMA"
  descargar "$TMP/pub.asc" "$PUBKEY_URL" || die "no pude descargar la llave pública de $PUBKEY_URL"
  # Llavero aislado y temporal: no se usa ni se crea el del usuario
  mkdir -m 700 "$G" || die "no puedo crear el llavero temporal"
  export GNUPGHOME="$G"
  "$GPG" --batch --quiet --import "$TMP/pub.asc" >/dev/null 2>"$TMP/gpg.err" \
    || die "la llave pública descargada no se pudo importar"
  # Fingerprints de las llaves primarias importadas (línea fpr que sigue a cada pub)
  "$GPG" --batch --with-colons --fingerprint 2>/dev/null \
    | awk -F: '$1=="pub"{p=1;next} $1=="fpr"&&p{print $10;p=0}' >"$TMP/fprs"
  grep -qx "$FPR" "$TMP/fprs" \
    || die "la llave pública descargada no coincide con el fingerprint fijado ($FPR)"
  "$GPG" --batch --status-fd 1 --verify "$TMP/$FIRMA" "$TMP/$SUMAS" >"$TMP/estado" 2>"$TMP/gpg.err" || true
  # gpg emite VALIDSIG también con llave expirada (EXPKEYSIG) o revocada (REVKEYSIG): no basta con VALIDSIG
  if awk '$2=="EXPKEYSIG"||$2=="REVKEYSIG"||$2=="KEYREVOKED"{f=1} END{exit !f}' "$TMP/estado"; then
    die "la llave que firmó $SUMAS está expirada o revocada: no se instala"
  fi
  if awk '$2=="BADSIG"||$2=="EXPSIG"{f=1} END{exit !f}' "$TMP/estado"; then
    die "la firma de $SUMAS no es válida: el archivo fue alterado, la firma expiró o está dañada"
  fi
  awk -v f="$FPR" '$2=="VALIDSIG" && $NF==f {ok=1} END{exit !ok}' "$TMP/estado" \
    || die "la firma de $SUMAS no fue hecha por la llave fijada ($FPR)"
  awk '$2=="GOODSIG"{ok=1} END{exit !ok}' "$TMP/estado" \
    || die "la firma de $SUMAS no es una firma buena y vigente"
  printf 'Firma verificada: %s (llave %s)\n' "$FIRMA" "$FPR"
fi

# Solo la línea de nuestro paquete; debe haber exactamente una
awk -v f="$PAQUETE" '$2 == f || $2 == "*" f { print }' "$TMP/$SUMAS" >"$TMP/linea"
[ "$(wc -l <"$TMP/linea")" -eq 1 ] || die "$SUMAS no trae una línea única para $PAQUETE"
(cd "$TMP" && sha256sum -c linea >/dev/null 2>&1) || die "el SHA256 no coincide: no se instala nada"
printf 'SHA256 verificado: '; awk '{print $1}' "$TMP/linea"

# Contenido seguro: sin rutas absolutas, sin '..', sin enlaces simbólicos ni duros
tar -tzvf "$TMP/$PAQUETE" >"$TMP/lista" || die "el paquete no es un tar.gz válido"
if awk '{ t = substr($1,1,1); if (t == "l" || t == "h") bad = 1 } END { exit !bad }' "$TMP/lista"; then
  die "el paquete trae enlaces: no se instala"
fi
if awk '{ t = substr($1,1,1); if (t != "-" && t != "d") bad = 1 } END { exit !bad }' "$TMP/lista"; then
  die "el paquete trae entradas que no son archivos ni carpetas: no se instala"
fi
tar -tzf "$TMP/$PAQUETE" >"$TMP/nombres"
if awk '/^\// || /(^|\/)\.\.(\/|$)/ { bad = 1 } END { exit !bad }' "$TMP/nombres"; then
  die "el paquete trae rutas inseguras: no se instala"
fi

CREADO=0; [ -e "$DEST" ] || CREADO=1
mkdir -p "$DEST" || die "no puedo crear $DEST"
if ! tar -xzf "$TMP/$PAQUETE" --strip-components=1 -C "$DEST"; then
  # Sin instalación a medias: se deshace solo lo que esta corrida creó
  if [ "$CREADO" -eq 1 ]; then rm -rf "$DEST"; fi
  die "falló la extracción"
fi

printf '\nInstalado en %s\n' "$DEST"
printf 'Siguiente paso (audita este host, pide confirmar el aviso):\n'
printf '  sudo bash %s/auditoria-root-acceso.sh --all\n' "$DEST"
printf 'O audita otro host desde este equipo:\n'
printf '  %s/auditar-host.sh usuario@host\n' "$DEST"
