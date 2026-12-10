#!/usr/bin/env bash
# test-sin-instalar.sh — política de SOLO LECTURA: los scripts de auditoría nunca instalan ni actualizan
# paquetes del host ni descargan paquetes; Lynis sale únicamente de vendor/lynis/. La prueba es estricta:
# solo ignora líneas que son enteramente un comentario (# ...); cualquier otra aparición (código, heredoc,
# cadena de ayuda) cuenta como hallazgo y se reporta como archivo:línea.
# Uso: ./tests/test-sin-instalar.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

ARCHIVOS="auditoria-host-linux.sh auditoria-root-acceso.sh auditar-host.sh"

# prohibe <descripción> <ERE>: por cada archivo, busca el patrón en líneas no-comentario.
prohibe() {
  local desc="$1" re="$2" f hits
  for f in $ARCHIVOS; do
    if [ ! -f "$AQUI/$f" ]; then bad "$desc — $f no existe"; continue; fi
    hits="$(awk -v re="$re" -v f="$f" '$0 !~ /^[[:space:]]*#/ && $0 ~ re {printf "%s:%d: %s\n", f, NR, $0}' "$AQUI/$f")"
    if [ -z "$hits" ]; then ok "$f: sin $desc"
    else bad "$f: contiene $desc"; printf '%s\n' "$hits" | sed 's/^/        /'; fi
  done
}

SEP='(^|[[:space:];&|(`])'
prohibe "apt-get update|install|upgrade|dist-upgrade" "${SEP}apt-get([[:space:]]+-[^[:space:]]+)*[[:space:]]+(update|install|upgrade|dist-upgrade)"
prohibe "apt install|upgrade|update"                  "${SEP}apt([[:space:]]+-[^[:space:]]+)*[[:space:]]+(install|upgrade|update|full-upgrade)"
prohibe "dnf|yum install|upgrade|update"              "${SEP}(dnf|yum)([[:space:]]+-[^[:space:]]+)*[[:space:]]+(install|upgrade|update)"
prohibe "gestor genérico \${PKG_MGR} install|upgrade|update" '\$\{?PKG_MGR\}?([[:space:]]+-[^[:space:]]+)*[[:space:]]+(install|upgrade|update)'
prohibe "zypper install|update|refresh"               "${SEP}zypper([[:space:]]+-[^[:space:]]+)*[[:space:]]+(install|update|refresh)"
prohibe "pip install"                                 "${SEP}pip3?[[:space:]]+install"
prohibe "curl/wget (descarga)"                        "${SEP}(curl|wget)[[:space:]]+(-|https?:|ftp:)"

# Las funciones de instalar/actualizar paquete no deben existir ni invocarse. Las write_*_recommendation
# (solo escriben texto) se excluyen del chequeo de nombre; si una invocara un gestor de paquetes, los
# patrones prohibe() de arriba (que barren todo el archivo) igual fallarían.
for f in $ARCHIVOS; do
  [ -f "$AQUI/$f" ] || continue
  hits="$(awk -v f="$f" '$0 !~ /^[[:space:]]*#/ && ($0 ~ /^[[:space:]]*(function[[:space:]]+)?(try_install|update_installed_package)[[:space:]]*(\(\))?/ || $0 ~ /(^|[[:space:];&|(`!])(try_install|update_installed_package)([[:space:]]|$)/) {printf "%s:%d: %s\n", f, NR, $0}' "$AQUI/$f")"
  if [ -z "$hits" ]; then ok "$f: sin funciones/llamadas try_install ni update_installed_package"
  else bad "$f: existen funciones/llamadas de instalar o actualizar paquete"; printf '%s\n' "$hits" | sed 's/^/        /'; fi
  hits="$(awk -v f="$f" '$0 !~ /^[[:space:]]*#/ && $0 !~ /^[[:space:]]*(function[[:space:]]+)?write_[A-Za-z0-9_]*_recommendation[[:space:]]*\(\)/ && $0 ~ /^[[:space:]]*(function[[:space:]]+)?[A-Za-z0-9_]*(install|upgrade)[A-Za-z0-9_]*[[:space:]]*\(\)/ {printf "%s:%d: %s\n", f, NR, $0}' "$AQUI/$f")"
  if [ -z "$hits" ]; then ok "$f: sin otra función *install*/*upgrade*"
  else bad "$f: función con nombre *install*/*upgrade*"; printf '%s\n' "$hits" | sed 's/^/        /'; fi
done

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
