#!/usr/bin/env bash
# install.sh — instala auditoria-linux verificando el SHA256 del paquete antes de extraerlo.
# Uso:
#   curl -fsSL https://github.com/terracenter/auditoria-linux/releases/latest/download/install.sh | bash
#   curl -fsSL .../install.sh | bash -s -- -d /ruta/destino -v v0.13.0
# Opciones:
#   -d DIR   carpeta de instalación (por defecto ~/auditoria-linux; debe no existir o estar vacía)
#   -v TAG   versión a instalar (por defecto la última release)
# No usa sudo, no ejecuta nada del paquete y no deja nada fuera de DIR (usa un temporal que borra).
# Si el SHA256 no coincide, no extrae nada y termina con error.
set -euo pipefail

REPO="terracenter/auditoria-linux"
BASE="${AUDITORIA_BASE_URL:-https://github.com/$REPO/releases}"
PAQUETE="auditoria-linux.tar.gz"
SUMAS="SHA256SUMS"
DEST="$HOME/auditoria-linux"
VERSION="latest"

die() { printf 'FALLO: %s\n' "$*" >&2; exit 1; }

while getopts "d:v:h" op; do
  case "$op" in
    d) DEST="$OPTARG" ;;
    v) VERSION="$OPTARG" ;;
    h) sed -n '2,10p' "$0" 2>/dev/null || true; exit 0 ;;
    *) die "opción inválida (use -d DIR o -v TAG)" ;;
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

if [ -e "$DEST" ]; then
  [ -d "$DEST" ] && [ ! -L "$DEST" ] || die "$DEST existe y no es una carpeta"
  [ -z "$(ls -A "$DEST")" ] || die "$DEST ya tiene contenido; elija otra carpeta con -d"
fi

TMP="$(mktemp -d)" || die "no puedo crear un directorio temporal"
trap 'rm -rf "$TMP"' EXIT

printf 'Descargando %s (%s)\n' "$PAQUETE" "$VERSION"
curl -fsSL -o "$TMP/$PAQUETE" "$URL/$PAQUETE" || die "no pude descargar $PAQUETE"
curl -fsSL -o "$TMP/$SUMAS" "$URL/$SUMAS" || die "no pude descargar $SUMAS"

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
tar -tzf "$TMP/$PAQUETE" >"$TMP/nombres"
if awk '/^\// || /(^|\/)\.\.(\/|$)/ { bad = 1 } END { exit !bad }' "$TMP/nombres"; then
  die "el paquete trae rutas inseguras: no se instala"
fi

mkdir -p "$DEST" || die "no puedo crear $DEST"
tar -xzf "$TMP/$PAQUETE" --strip-components=1 -C "$DEST" || die "falló la extracción"

printf '\nInstalado en %s\n' "$DEST"
printf 'Siguiente paso (audita este host, pide confirmar el aviso):\n'
printf '  sudo bash %s/auditoria-root-acceso.sh --all\n' "$DEST"
printf 'O audita otro host desde este equipo:\n'
printf '  %s/auditar-host.sh usuario@host\n' "$DEST"
