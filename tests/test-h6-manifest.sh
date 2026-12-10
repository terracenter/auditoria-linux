#!/usr/bin/env bash
# test-h6-manifest.sh — H6 (revisión 12, decisión D4): el MANIFEST.txt es completo y verificable.
# Invariantes que mide (comportamiento, no solo texto):
#  - operador, autorización y ticket son PREGUNTAS OPCIONALES del script (no opciones de línea de comandos)
#  - con -y o sin terminal el script NO pregunta y registra "no registrada" en los tres campos
#  - con terminal pregunta, muestra un resumen, pide confirmar y permite corregir; lo vacío = "no registrada"
#  - el MANIFEST trae esos tres campos, la hora en UTC (zona explícita) y el sha256 de CADA archivo de la evidencia
#  - los hashes del MANIFEST coinciden con sha256sum real (y una alteración posterior los rompe)
#  - auditoria-host-linux.sh también genera MANIFEST dentro del paquete, con lo mismo
# Sin red, sin root real, sin sudo: root simulado con `unshare -Ur`; terminal simulada con `script` (pty).
# Uso: ./tests/test-h6-manifest.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTSH="$AQUI/auditoria-root-acceso.sh"; HOSTSH="$AQUI/auditoria-host-linux.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/h6.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ -f "$ROOTSH" ] && [ -f "$HOSTSH" ] || { echo "faltan los scripts"; exit 2; }
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible"; exit 77; }
command -v script >/dev/null 2>&1 || { echo "falta script (util-linux)"; exit 77; }
NR="no registrada"
mget() { sed -n "s/^$1=//p" "$2" | head -1; }

# --- 0. las preguntas no son opciones de línea de comandos ---
for f in "$ROOTSH" "$HOSTSH"; do
  if awk '/^[[:space:]]*(--?(operador|autoriza[a-z]*|ticket)|--?(operator|ticket))[|)]/{x=1} END{exit !x}' "$f"; then
    bad "$(basename "$f"): operador/autorización/ticket NO deben ser opciones de línea de comandos"
  else ok "$(basename "$f"): operador/autorización/ticket no son opciones de línea de comandos"; fi
done

# --- 1. paso 9 del root-acceso (función extraída; ESTADO y EVID de fixture) ---
P9="$T/paso9.sh"; sed -n '/^paso_09_empaquetar() {/,/^}/p' "$ROOTSH" >"$P9"
[ -s "$P9" ] && ok "extraído paso_09_empaquetar" || bad "no se encontró paso_09_empaquetar"
# paso9 <dir> [OPERADOR AUTORIZACION TICKET]: arma una evidencia falsa y corre el paso; MANIFEST en $dir/out/auditoria-root-host-TS/
paso9() {
  local d="$1"; shift; local base="$d/out/auditoria-root-host-20260101T000000Z"
  mkdir -p "$base/sub dir" "$base/lynis-run" "$base/.gnupg"
  printf 'uno\n' >"$base/01-preflight.txt"; printf 'dos con espacio\n' >"$base/sub dir/02 resumen.txt"
  printf 'excluido\n' >"$base/lynis-run/x"; printf 'excluido\n' >"$base/.gnupg/k"
  (
    OUT_BASE="$d/out"; HOST=host; TS=20260101T000000Z; EVID="$base"; VERSION="0.0.0"
    if [ $# -ge 3 ]; then OPERADOR="$1"; AUTORIZACION="$2"; TICKET="$3"; fi
    declare -A ESTADO=([1]=ok [2]=ok [3]=ok [4]=ok [5]=ok [6]=ok [7]=ok [8]=ok)
    say() { printf '%s\n' "$*"; }
    devolver_dueno() { :; }
    . "$P9"; paso_09_empaquetar
  ) >"$d/salida" 2>&1
  M="$base/MANIFEST.txt"; EV="$base"
}

D1="$T/a"; paso9 "$D1"
[ -s "$M" ] && ok "sin datos: el paso 9 deja MANIFEST.txt" || bad "sin datos: no hay MANIFEST.txt" "$(cat "$D1/salida")"
for k in operador autorizacion ticket; do
  [ "$(mget "$k" "$M")" = "$NR" ] && ok "sin datos: $k = '$NR'" || bad "sin datos: $k = '$NR'" "obtenido: '$(mget "$k" "$M")'"
done
D2="$T/b"; paso9 "$D2" "Ana Pérez" "AUT-2026-77 (Elio Mora)" "TK-1234"
[ "$(mget operador "$M")" = "Ana Pérez" ] && ok "con datos: operador = valor dado" || bad "con datos: operador" "'$(mget operador "$M")'"
[ "$(mget autorizacion "$M")" = "AUT-2026-77 (Elio Mora)" ] && ok "con datos: autorizacion = valor dado" || bad "con datos: autorizacion" "'$(mget autorizacion "$M")'"
[ "$(mget ticket "$M")" = "TK-1234" ] && ok "con datos: ticket = valor dado" || bad "con datos: ticket" "'$(mget ticket "$M")'"
# vacío explícito (variable definida pero vacía) también es "no registrada"
D2b="$T/b2"; paso9 "$D2b" "" "" ""
[ "$(mget operador "$M")" = "$NR" ] && [ "$(mget ticket "$M")" = "$NR" ] && ok "campos vacíos: 'no registrada'" || bad "campos vacíos: 'no registrada'"

# zona horaria: la marca del MANIFEST es UTC explícita
FE="$(mget fecha "$M")"
printf '%s' "$FE" | grep -qE '^[0-9]{8}T[0-9]{6}Z$|^[0-9]{8}-[0-9]{6}Z$' && ok "MANIFEST: fecha con zona UTC ($FE)" || bad "MANIFEST: fecha con zona UTC" "fecha='$FE'"
FU="$(mget fecha_iso "$M")"
printf '%s' "$FU" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9:]{8} ?(Z|UTC|[+-][0-9]{2}:?[0-9]{2})$' && ok "MANIFEST: fecha_iso con zona ($FU)" || bad "MANIFEST: fecha_iso con zona" "fecha_iso='$FU'"
# el TS real del script lleva zona
TSLINE="$(grep -m1 '^TS=' "$ROOTSH")"; TSV="$(eval "$TSLINE"; printf '%s' "$TS")"
printf '%s' "$TSV" | grep -qE '^[0-9]{8}[-T][0-9]{6}Z$' && ok "TS del script lleva zona UTC ($TSV)" || bad "TS del script lleva zona UTC" "TS='$TSV'"

# hash por archivo: coincide con sha256sum real y cubre todos los archivos (menos MANIFEST, lynis-run y .gnupg)
HL="$T/hashes.txt"; grep -E '^[0-9a-f]{64}  ' "$M" >"$HL"
ESP="$(cd "$EV" && find . -type f ! -name MANIFEST.txt ! -path './lynis-run/*' ! -path './.gnupg/*' | LC_ALL=C sort | tr '\n' '|')"
GOT="$(sed 's/^[0-9a-f]\{64\}  //' "$HL" | LC_ALL=C sort | tr '\n' '|')"
[ -n "$GOT" ] && [ "$GOT" = "$ESP" ] && ok "MANIFEST: hay un sha256 por cada archivo de la evidencia (con espacios en el nombre)" || bad "MANIFEST: un sha256 por archivo" "esperado: $ESP / manifest: $GOT"
if ( cd "$EV" && sha256sum -c "$HL" >/dev/null 2>&1 ); then ok "MANIFEST: los hashes coinciden con sha256sum real"; else bad "MANIFEST: los hashes coinciden con sha256sum real"; fi
printf 'alterado\n' >>"$EV/01-preflight.txt"
if ( cd "$EV" && sha256sum -c "$HL" >/dev/null 2>&1 ); then bad "control: alterar un archivo debe romper la verificación"; else ok "control: alterar un archivo rompe la verificación"; fi
! grep -qE '  \./(lynis-run|\.gnupg)/' "$M" && ok "MANIFEST: no lista lynis-run ni .gnupg (no van en el paquete)" || bad "MANIFEST: lista lynis-run o .gnupg"

# --- 2. preguntas del root-acceso (función pedir_registro extraída) ---
PR="$T/pedir.sh"; sed -n '/^pedir_registro() {/,/^}/p' "$ROOTSH" >"$PR"
[ -s "$PR" ] && ok "extraída pedir_registro" || bad "no se encontró pedir_registro en auditoria-root-acceso.sh"
cat >"$T/pr-run.sh" <<'EOF'
ASSUME_YES="$1"; OPERADOR=""; AUTORIZACION=""; TICKET=""
say() { printf '%s\n' "$*"; }
. "$2"; pedir_registro
printf 'OPERADOR=[%s]\nAUTORIZACION=[%s]\nTICKET=[%s]\n' "$OPERADOR" "$AUTORIZACION" "$TICKET" >"$3"
EOF
# con -y: no lee nada aunque haya terminal
rm -f "$T/r1"; printf 'NO-DEBE-LEER\nNO\nNO\nsi\n' | script -qec "bash $T/pr-run.sh 1 $PR $T/r1" /dev/null >/dev/null 2>&1
[ "$(cat "$T/r1" 2>/dev/null)" = "OPERADOR=[$NR]
AUTORIZACION=[$NR]
TICKET=[$NR]" ] && ok "con -y (aun con terminal): no pregunta y registra 'no registrada'" || bad "con -y: 'no registrada' sin preguntar" "$(cat "$T/r1" 2>/dev/null)"
# sin terminal (stdin /dev/null) y sin -y: no se cuelga y registra 'no registrada'
rm -f "$T/r2"; timeout 20 bash "$T/pr-run.sh" 0 "$PR" "$T/r2" </dev/null >/dev/null 2>&1; rc=$?
[ "$rc" -eq 0 ] && [ "$(cat "$T/r2" 2>/dev/null)" = "OPERADOR=[$NR]
AUTORIZACION=[$NR]
TICKET=[$NR]" ] && ok "sin terminal: no pregunta y registra 'no registrada' (rc=0)" || bad "sin terminal: 'no registrada'" "rc=$rc $(cat "$T/r2" 2>/dev/null)"
# con terminal: responde las 3 y confirma
rm -f "$T/r3"; printf 'Ana Pérez\nAUT-77\nTK-9\nsi\n' | timeout 30 script -qec "bash $T/pr-run.sh 0 $PR $T/r3" /dev/null >"$T/r3.tty" 2>&1
[ "$(cat "$T/r3" 2>/dev/null)" = "OPERADOR=[Ana Pérez]
AUTORIZACION=[AUT-77]
TICKET=[TK-9]" ] && ok "con terminal: toma operador/autorización/ticket de las preguntas" || bad "con terminal: valores de las preguntas" "$(cat "$T/r3" 2>/dev/null)"
grep -qi 'resumen' "$T/r3.tty" && grep -qi 'confirm' "$T/r3.tty" && ok "con terminal: muestra un resumen y pide confirmar antes de seguir" || bad "con terminal: resumen" "$(tail -5 "$T/r3.tty")"
# con terminal: Enter vacío en todo = no registrada
rm -f "$T/r4"; printf '\n\n\nsi\n' | timeout 30 script -qec "bash $T/pr-run.sh 0 $PR $T/r4" /dev/null >/dev/null 2>&1
[ "$(cat "$T/r4" 2>/dev/null)" = "OPERADOR=[$NR]
AUTORIZACION=[$NR]
TICKET=[$NR]" ] && ok "con terminal: respuestas vacías = 'no registrada'" || bad "con terminal: vacío = 'no registrada'" "$(cat "$T/r4" 2>/dev/null)"
# con terminal: negar la confirmación permite corregir
rm -f "$T/r5"; printf 'Mal\nMal\nMal\nno\nBien\nAUT-2\n\nsi\n' | timeout 30 script -qec "bash $T/pr-run.sh 0 $PR $T/r5" /dev/null >/dev/null 2>&1
[ "$(cat "$T/r5" 2>/dev/null)" = "OPERADOR=[Bien]
AUTORIZACION=[AUT-2]
TICKET=[$NR]" ] && ok "con terminal: 'no' en la confirmación vuelve a preguntar y queda la corrección" || bad "con terminal: corregir tras 'no'" "$(cat "$T/r5" 2>/dev/null)"

# --- 3. auditoria-host-linux.sh: el paquete trae MANIFEST (corrida real simulada, sin red ni sudo) ---
FH="$T/home"; mkdir -p "$FH"
corre_host() { # <nombre-salida> <modo: sin-tty|tty> [entrada-tty]
  local out="$FH/$1"; rm -rf "$out" "$out.tar.gz"
  if [ "$2" = tty ]; then
    ( cd "$FH" && printf '%b' "$3" | env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $out --skip-lynis --sin-internet --no-send" /dev/null >"$T/h-out" 2>&1 )
  else
    ( cd "$FH" && env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$out" --skip-lynis --sin-internet </dev/null >"$T/h-out" 2>&1 )
  fi
  HRC=$?; HTAR="$out.tar.gz"
}
extrae_manifest() { # <tarball> -> deja $T/x/<dir>/MANIFEST.txt
  rm -rf "$T/x"; mkdir -p "$T/x"; tar -xzf "$1" -C "$T/x" 2>/dev/null; XM="$(find "$T/x" -name MANIFEST.txt | head -1)"; XD="$(dirname "${XM:-$T/x/none}")"
}
corre_host h6a sin-tty
if [ -f "$HTAR" ]; then
  ok "host-linux (-y, sin terminal): produce el paquete (rc=$HRC)"
  extrae_manifest "$HTAR"
  if [ -n "$XM" ] && [ -s "$XM" ]; then
    ok "host-linux: el paquete trae MANIFEST.txt"
    for k in operador autorizacion ticket; do
      [ "$(mget "$k" "$XM")" = "$NR" ] && ok "host-linux (-y): $k = '$NR'" || bad "host-linux (-y): $k = '$NR'" "'$(mget "$k" "$XM")'"
    done
    [ "$(mget version "$XM")" = "$(tr -d '[:space:]' <"$AQUI/VERSION")" ] && ok "host-linux: MANIFEST con la versión de VERSION" || bad "host-linux: versión en MANIFEST" "'$(mget version "$XM")'"
    [ "$(mget sha256_script "$XM")" = "$(sha256sum "$HOSTSH" | cut -d' ' -f1)" ] && ok "host-linux: sha256_script coincide con el script real" || bad "host-linux: sha256_script"
    printf '%s' "$(mget fecha "$XM")" | grep -qE '^[0-9]{8}[-T][0-9]{6}Z$|^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$' && ok "host-linux: fecha con zona UTC ($(mget fecha "$XM"))" || bad "host-linux: fecha con zona UTC" "'$(mget fecha "$XM")'"
    grep -E '^[0-9a-f]{64}  ' "$XM" >"$T/hh.txt"
    NF="$(cd "$XD" && find . -type f ! -name MANIFEST.txt | wc -l)"; NH="$(wc -l <"$T/hh.txt")"
    [ "$NH" -gt 0 ] && [ "$NH" -eq "$NF" ] && ok "host-linux: un sha256 por cada archivo del paquete ($NH de $NF)" || bad "host-linux: un sha256 por archivo" "hashes=$NH archivos=$NF"
    ( cd "$XD" && sha256sum -c "$T/hh.txt" >/dev/null 2>&1 ) && ok "host-linux: los hashes coinciden con sha256sum real sobre el paquete extraído" || bad "host-linux: los hashes no coinciden"
  else bad "host-linux: el paquete trae MANIFEST.txt" "contenido: $(tar -tzf "$HTAR" | head -5 | tr '\n' ' ')"; fi
else bad "host-linux (-y, sin terminal): produce el paquete" "rc=$HRC $(tail -3 "$T/h-out")"; fi

corre_host h6b tty 'si\nCarla Ruiz\nAUT-2026-5\nTK-55\nsi\n'
if [ -f "$HTAR" ]; then
  extrae_manifest "$HTAR"
  if [ -n "$XM" ]; then
    [ "$(mget operador "$XM")" = "Carla Ruiz" ] && [ "$(mget autorizacion "$XM")" = "AUT-2026-5" ] && [ "$(mget ticket "$XM")" = "TK-55" ] \
      && ok "host-linux (con terminal): MANIFEST con operador/autorización/ticket dados en las preguntas" \
      || bad "host-linux (con terminal): valores de las preguntas" "op='$(mget operador "$XM")' aut='$(mget autorizacion "$XM")' tk='$(mget ticket "$XM")'"
  else bad "host-linux (con terminal): MANIFEST en el paquete"; fi
else bad "host-linux (con terminal): produce el paquete" "rc=$HRC $(tail -5 "$T/h-out")"; fi


# --- 4. Uso normal: bajo sudo (SUDO_USER definido y distinto de root) el script escribe al log DESPUÉS de crear el
# MANIFEST (ownership). El hash de cada archivo, consolidated.log incluido, debe coincidir con el paquete. Se repite 3
# veces: el tee del log es asíncrono y la carrera no siempre se ve en una sola corrida.
for i in 1 2 3; do
  out="$FH/h6s$i"; rm -rf "$out" "$out.tar.gz"
  ( cd "$FH" && env USER=qa-noexiste SUDO_USER=qa-noexiste HOME="$FH" timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$out" --skip-lynis --sin-internet </dev/null >"$T/h-out" 2>&1 ); HRC=$?
  if [ -f "$out.tar.gz" ]; then
    extrae_manifest "$out.tar.gz"
    grep -E '^[0-9a-f]{64}  ' "$XM" >"$T/hs.txt"
    if ( cd "$XD" && sha256sum -c "$T/hs.txt" >"$T/hs.out" 2>&1 ); then ok "host-linux con SUDO_USER (corrida $i): sha256sum -c del MANIFEST sin FAILED"
    else bad "host-linux con SUDO_USER (corrida $i): sha256sum -c del MANIFEST" "$(grep -v ': OK$' "$T/hs.out" | head -3)"; fi
    awk 'NF>=2{print $2}' "$T/hs.txt" | grep -qx './logs/consolidated.log' && ok "host-linux con SUDO_USER (corrida $i): consolidated.log va hasheado" || bad "host-linux con SUDO_USER (corrida $i): consolidated.log hasheado"
    [ "$(mget log_consolidado_sellado "$XM")" = si ] && ok "host-linux con SUDO_USER (corrida $i): MANIFEST declara log_consolidado_sellado=si" || bad "host-linux con SUDO_USER (corrida $i): log sellado" "'$(mget log_consolidado_sellado "$XM")'"
  else bad "host-linux con SUDO_USER (corrida $i): produce el paquete" "rc=$HRC $(tail -3 "$T/h-out")"; fi
done

# --- 5. stdout NO es el terminal (archivo o pipe) pero la entrada sí: el fd del TTY de las preguntas no puede pisarse ---
# Regresión: el sellado del log guardaba los fds originales en el 3, el mismo que abre prompt_read sobre /dev/tty.
for modo in archivo pipe; do
  out="$FH/h6t-$modo"; rm -rf "$out" "$out.tar.gz"; sal="$T/h6t-$modo.stdout"
  if [ "$modo" = archivo ]; then redir="> $sal 2>&1"; else redir="2>&1 | cat > $sal"; fi
  ( cd "$FH" && printf 'si\nDiego Mora\nAUT-2026-9\nTK-909\nsi\nn\nn\nn\nn\nn\n' | env -u SUDO_USER USER=qa-noexiste HOME="$FH" timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $out --skip-lynis --sin-internet $redir" /dev/null >/dev/null 2>&1 )
  if [ -f "$out.tar.gz" ]; then
    extrae_manifest "$out.tar.gz"
    [ "$(mget operador "$XM")" = "Diego Mora" ] && [ "$(mget autorizacion "$XM")" = "AUT-2026-9" ] && [ "$(mget ticket "$XM")" = "TK-909" ] \
      && ok "host-linux (stdout a $modo, entrada por terminal): operador/autorización/ticket llegan al MANIFEST" \
      || bad "host-linux (stdout a $modo): datos tecleados en el MANIFEST" "op='$(mget operador "$XM")' aut='$(mget autorizacion "$XM")' tk='$(mget ticket "$XM")'"
    ( cd "$XD" && sha256sum -c <(grep -E '^[0-9a-f]{64}  ' "$XM") >/dev/null 2>&1 ) && ok "host-linux (stdout a $modo): hashes del MANIFEST coinciden" || bad "host-linux (stdout a $modo): hashes del MANIFEST"
  else bad "host-linux (stdout a $modo): produce el paquete" "$(tail -3 "$sal" 2>/dev/null | cut -c1-200)"; fi
  if grep -aqi 'Bad file descriptor\|read error' "$sal" 2>/dev/null; then bad "host-linux (stdout a $modo): sin 'Bad file descriptor' en la salida" "$(grep -ai 'Bad file descriptor\|read error' "$sal" | head -2 | cut -c1-200)"; else ok "host-linux (stdout a $modo): sin 'Bad file descriptor' en la salida"; fi
done
printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
