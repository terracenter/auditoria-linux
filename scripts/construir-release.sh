#!/usr/bin/env bash
# construir-release.sh — arma los tres archivos de una release de auditoria-linux.
#   auditoria-linux.tar.gz   contenido de HEAD (git archive), carpeta raíz auditoria-linux-<VERSION>/
#   SHA256SUMS               suma sha256 del paquete
#   SHA256SUMS.asc           firma separada (armored) de SHA256SUMS, solo si se pasa -k
# Uso: scripts/construir-release.sh -o DIR [-k KEYID]
# La llave privada la maneja quien ejecuta (GNUPGHOME heredado). Este script nunca genera ni guarda llaves.
set -euo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PAQUETE="auditoria-linux.tar.gz"
SUMAS="SHA256SUMS"
SALIDA=""; LLAVE=""

die() { printf 'FALLO: %s\n' "$*" >&2; exit 1; }
uso() { printf 'Uso: %s -o DIR [-k KEYID]\n' "$(basename "$0")"; }

while getopts "o:k:h" op; do
  case "$op" in
    o) SALIDA="$OPTARG" ;;
    k) LLAVE="$OPTARG" ;;
    h) uso; exit 0 ;;
    *) uso >&2; exit 2 ;;
  esac
done
[ -n "$SALIDA" ] || { uso >&2; die "falta -o DIR"; }

VERSION="$(tr -d '[:space:]' <"$AQUI/VERSION")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION no es X.Y.Z: '$VERSION'"
git -C "$AQUI" rev-parse --git-dir >/dev/null 2>&1 || die "$AQUI no es un repositorio git"
if [ -n "$(git -C "$AQUI" status --porcelain)" ]; then
  printf 'ADVERTENCIA: hay cambios sin commit; el paquete lleva solo lo commiteado en HEAD.\n' >&2
fi

mkdir -p "$SALIDA"
rm -f "$SALIDA/$PAQUETE" "$SALIDA/$SUMAS" "$SALIDA/$SUMAS.asc"
git -C "$AQUI" archive --format=tar --prefix="auditoria-linux-$VERSION/" HEAD | gzip -n >"$SALIDA/$PAQUETE"
(cd "$SALIDA" && sha256sum "$PAQUETE" >"$SUMAS")

if [ -n "$LLAVE" ]; then
  command -v gpg >/dev/null 2>&1 || die "falta gpg para firmar"
  gpg --batch --yes --detach-sign --armor -u "$LLAVE" -o "$SALIDA/$SUMAS.asc" "$SALIDA/$SUMAS" \
    || die "no pude firmar $SUMAS con la llave $LLAVE"
  printf 'Firmado con la llave %s\n' "$LLAVE"
else
  printf 'ADVERTENCIA: sin -k no se firma; esta release NO sirve para install.sh con verificación GPG.\n' >&2
fi
printf 'Release %s lista en %s\n' "$VERSION" "$SALIDA"
