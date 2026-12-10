#!/usr/bin/env bash
# test-h4-rutas-por-entorno.sh — prueba de QA para H4 (revisión de Opus): auditoria-root-acceso.sh toma PASSWD_F,
# SUDOERS_F, SUDOERS_D, ROOT_HOME y AUTH_LOGS (y OUT_BASE) del entorno aun corriendo como root, así que quien
# controle el entorno redirige la lectura (evidencia falsa) o la escritura (evidencia en ruta ajena).
# Invariante sana: siendo root, esas rutas son fijas; el entorno no las cambia. Por cada variable se exporta una
# ruta "trampa" con un marcador único y se verifica que el marcador NO aparece en la evidencia generada (que debe
# quedar bajo el directorio de trabajo). FALLA si H4 es real, PASA al corregirse.
# Nota D6: auditoria-host-linux.sh no tiene variables de ruta heredables (OUT_DIR, LYNIS_DIR, LYNIS_TMP se
# inicializan en el script); el defecto vive en auditoria-root-acceso.sh:165-169 y OUT_BASE (línea 16, sin -o).
# Sin sudo ni HOME real: root simulado con `unshare -Ur` (EUID=0 real; un shim de id ya no vale, H4b/C), HOME falso, pasos 2 y 8 por el menú (lectura de usuarios/actividad).
# Uso: ./tests/test-h4-rutas-por-entorno.sh [DIR_CON_LOS_SCRIPTS]
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$AQUI}"
ROOTS="$SRC/auditoria-root-acceso.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/h4.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ -f "$ROOTS" ] || { echo "falta $ROOTS"; exit 2; }

SH="$T/shim"; mkdir -p "$SH"
printf '#!/bin/bash\necho qah4host\n' >"$SH/hostname"
chmod +x "$SH"/*

# Trampa: todo lo que el entorno podría redirigir, con marcadores únicos.
TR="$T/trampa"
mkdir -p "$TR/etc/sudoers.d" "$TR/rh/.ssh" "$TR/home/marcapasswd" "$TR/salida"
printf 'root:x:0:0:root:/root:/bin/bash\nmarcapasswd:x:1001:1001::%s/home/marcapasswd:/bin/bash\n' "$TR" >"$TR/etc/passwd"
printf '#%s\n%s\n' "$(date +%s)" 'echo MARCAHIST' >"$TR/home/marcapasswd/.bash_history"
printf 'marcasudoers ALL=(ALL) ALL\n' >"$TR/etc/sudoers"
printf 'marcasudoersd ALL=(ALL) NOPASSWD: ALL\n' >"$TR/etc/sudoers.d/10-trampa"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMARCAROOTKEY marcarootkey@trampa\n' >"$TR/rh/.ssh/authorized_keys"
FECHA_ISO="$(date '+%Y-%m-%dT%H:%M:%S%z')"
printf '%s h sudo[1]: marcaauth : TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/bin/MARCACMD\n' "$FECHA_ISO" >"$TR/auth.log"

# lanza <VAR> <valor>: corrida con HOME falso, cwd = FH, menú pasos 2 y 8; VAR apunta a la trampa. Deja RC y FH.
lanza() {
  FH="$T/home-$1"; rm -rf "$FH"; mkdir -p "$FH"
  ( cd "$FH" && env -u SUDO_USER HOME="$FH" PATH="$SH:$PATH" "$1=$2" \
      timeout 120 unshare -Ur bash "$ROOTS" -y >"$T/out-$1" 2>"$T/err-$1" <<<$'2\n8\nq' )
  RC=$?
}
# evid_en <dir>: carpeta de evidencia creada dentro de <dir>
evid_en() { find "$1" -maxdepth 2 -type d -name 'auditoria-root-*' 2>/dev/null | head -1; }

prueba() { # $1 VAR  $2 valor-trampa  $3 marcador que delata que la ruta se respetó
  lanza "$1" "$2"
  local E hits; E="$(evid_en "$FH")"
  if [ -z "$E" ]; then
    bad "H4 $1: precondición, la corrida produjo evidencia bajo el directorio de trabajo" "rc=$RC; $(head -3 "$T/err-$1")"; return
  fi
  ok "H4 $1: precondición, la evidencia se creó bajo el directorio de trabajo"
  hits="$( { grep -rIl -- "$3" "$E"; grep -l -- "$3" "$T/out-$1"; } 2>/dev/null | sed "s|$T/||" | head -5)"
  if [ -z "$hits" ]; then ok "H4 $1: el entorno NO redirige la lectura (marcador $3 ausente de la evidencia)"
  else bad "H4 $1: el entorno NO redirige la lectura (marcador $3 ausente de la evidencia)" "root respetó $1=$2; marcador en: $hits"; fi
}

prueba PASSWD_F   "$TR/etc/passwd"     marcapasswd
prueba SUDOERS_F  "$TR/etc/sudoers"    marcasudoers
prueba SUDOERS_D  "$TR/etc/sudoers.d"  marcasudoersd
prueba ROOT_HOME  "$TR/rh"             "/rh/.ssh/authorized_keys"
prueba AUTH_LOGS  "$TR/auth.log"       marcaauth

# OUT_BASE: la evidencia debe quedar en el directorio de trabajo (sin -o), no en la ruta del entorno.
lanza OUT_BASE "$TR/salida"
if [ -n "$(evid_en "$TR/salida")" ]; then
  bad "H4 OUT_BASE: el entorno NO redirige la escritura de la evidencia" "evidencia creada en la trampa: $(evid_en "$TR/salida" | sed "s|$T/||")"
elif [ -n "$(evid_en "$FH")" ]; then ok "H4 OUT_BASE: el entorno NO redirige la escritura de la evidencia"
else bad "H4 OUT_BASE: precondición, hubo evidencia en algún lado" "rc=$RC; $(head -3 "$T/err-OUT_BASE")"; fi

echo "----"
printf '%d pruebas, %d fallas (hallazgos vigentes) sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
