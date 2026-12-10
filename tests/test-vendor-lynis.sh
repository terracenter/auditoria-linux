#!/usr/bin/env bash
# test-vendor-lynis.sh — vendor/lynis: la huella de la llave de CISOfy que documenta el README
# coincide con la llave real, con la fijada en el script y con la firma del tarball; el README
# documenta plugins y licencia. Sin red, sin sudo (GNUPGHOME temporal).
# Uso: ./tests/test-vendor-lynis.sh   (LYNIS_README=<ruta> para probar otro README)
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
V="$AQUI/vendor/lynis"
README="${LYNIS_README:-$V/README.md}"
ROOTSH="$AQUI/auditoria-root-acceso.sh"
TAR="$V/lynis-3.1.7.tar.gz"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GNUPGHOME="$T/gnupg"; mkdir -m 700 "$GNUPGHOME"
FAIL=0; N=0
ok()   { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad()  { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# huellas del README (sin espacios) y de la llave real
RD_PRIM="$(grep -m1 'Huella primaria' "$README" | grep -oE '([0-9A-F]{4} *){10}' | head -1 | tr -d ' ')"
RD_SUB="$(grep -m1 'Subllave de firma' "$README" | grep -oE '([0-9A-F]{4} *){10}' | head -1 | tr -d ' ')"
COLONS="$(gpg --batch --show-keys --with-fingerprint --with-colons "$V/cisofy-software.pub" 2>/dev/null)"
KEY_PRIM="$(printf '%s\n' "$COLONS" | awk -F: '$1=="pub"{p=1;next} $1=="sub"{p=0} p&&$1=="fpr"{print $10; exit}')"
KEY_SUBS="$(printf '%s\n' "$COLONS" | awk -F: '$1=="sub"{s=1;next} s&&$1=="fpr"{print $10}')"
SCRIPT_FPR="$(grep -m1 'local LY_FPR=' "$ROOTSH" | grep -oE '[0-9A-F]{40}')"

check "README sin '[D] pendiente'"                       "! grep -q '\[D\] pendiente' '$README'"
check "huella primaria del README extraída (40 hex)"     "[ \${#RD_PRIM} -eq 40 ]"
check "subllave del README extraída (40 hex)"            "[ \${#RD_SUB} -eq 40 ]"
check "primaria del README == primaria de cisofy-software.pub" "[ -n '$KEY_PRIM' ] && [ '$RD_PRIM' = '$KEY_PRIM' ]"
check "subllave del README está entre las subllaves de cisofy-software.pub" "[ -n '$RD_SUB' ] && printf '%s\n' '$KEY_SUBS' | grep -qx '$RD_SUB'"
check "primaria del README == LY_FPR de auditoria-root-acceso.sh" "[ -n '$SCRIPT_FPR' ] && [ '$RD_PRIM' = '$SCRIPT_FPR' ]"

gpg --batch --import "$V/cisofy-software.pub" >/dev/null 2>&1
SIG="$(gpg --batch --status-fd 1 --verify "$V/lynis-3.1.7.tar.gz.asc" "$TAR" 2>/dev/null)"
VS="$(printf '%s\n' "$SIG" | awk '$2=="VALIDSIG"{print $3, $NF}')"
check "gpg --verify: VALIDSIG con la subllave del README"   "[ -n '$RD_SUB' ] && [ \"\$(printf '%s' \"\$VS\" | cut -d' ' -f1)\" = '$RD_SUB' ]"
check "gpg --verify: VALIDSIG con la primaria del README"   "[ -n '$RD_PRIM' ] && [ \"\$(printf '%s' \"\$VS\" | cut -d' ' -f2)\" = '$RD_PRIM' ]"
check "sha256sum -c SHA256SUMS"                          "(cd '$V' && sha256sum -c SHA256SUMS >/dev/null 2>&1)"

LISTA="$(tar -tzf "$TAR" | grep '/plugins/' | grep -v '/$' | sed 's|^[^/]*/||' | sort | tr '\n' ' ')"
check "tarball: solo plugins/README y plugins/custom_plugin.template" "[ '$LISTA' = 'plugins/README plugins/custom_plugin.template ' ]"
check "README documenta plugins (plugins/README, custom_plugin.template)" "grep -q 'plugins/README' '$README' && grep -q 'custom_plugin.template' '$README'"
check "README documenta licencia GPLv3"                  "grep -q 'GPLv3' '$README'"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
