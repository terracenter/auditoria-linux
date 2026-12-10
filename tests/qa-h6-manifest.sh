#!/usr/bin/env bash
# qa-h6-manifest.sh — pruebas de QA INDEPENDIENTE (Mandato 21) para H6: MANIFEST.txt completo y verificable.
# Escritas por QA, no dependen de tests/test-h6-manifest.sh del autor. Sin red, sin root real, sin sudo, sin symlinks:
# root simulado con `unshare -Ur`; terminal simulada con `script` (pty).
# Cada prueba falla si la afirmación fuera falsa (hay controles negativos).
# Uso: ./tests/qa-h6-manifest.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTSH="$AQUI/auditoria-root-acceso.sh"; HOSTSH="$AQUI/auditoria-host-linux.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/qah6.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible"; exit 77; }
command -v script >/dev/null || { echo "falta script"; exit 77; }
NR="no registrada"
mget() { sed -n "s/^$1=//p" "$2" | head -1; }
mcount() { grep -c "^$1=" "$2"; }
# parte de hashes del MANIFEST (todo lo que sigue a 'sha256_archivos:')
hashes() { sed -n '/^sha256_archivos:$/,$p' "$1" | sed '1d'; }
# cabecera (antes de sha256_archivos:)
cabecera() { sed -n '1,/^sha256_archivos:$/p' "$1"; }

# ========== A. paso 9 de root-acceso con nombres hostiles (extraído del script real) ==========
P9="$T/p9.sh"; sed -n '/^paso_09_empaquetar() {/,/^}/p' "$ROOTSH" >"$P9"
[ -s "$P9" ] && ok "A0 extraído paso_09_empaquetar del script real" || bad "A0 no se extrajo paso_09_empaquetar"
base="$T/ev/auditoria-root-h-20260101T000000Z"
mkdir -p "$base/sub dir" "$base/lynis-run" "$base/.gnupg"
printf 'a\n' >"$base/normal.txt"
printf 'b\n' >"$base/con espacio.txt"
printf 'c\n' >"$base/sub dir/hijo dos.txt"
printf 'd\n' >"$base/back\\slash.txt"
printf 'e\n' >"$base/sal"$'\n'"to.txt"
printf 'f\n' >"$base/-guion.txt"
printf 'g\n' >"$base/tab"$'\t'"ulado.txt"
printf 'x\n' >"$base/lynis-run/x"; printf 'x\n' >"$base/.gnupg/k"
(
  OUT_BASE="$T/ev"; HOST=h; TS=20260101T000000Z; EVID="$base"; VERSION=0.15.0
  OPERADOR="Op"; AUTORIZACION="Aut"; TICKET="TK"
  declare -A ESTADO=([1]=ok [2]=ok [3]=ok [4]=ok [5]=ok [6]=ok [7]=ok [8]=ok)
  say() { printf '%s\n' "$*"; }; devolver_dueno() { :; }
  . "$P9"; paso_09_empaquetar
) >"$T/p9.out" 2>&1
M="$base/MANIFEST.txt"
[ -s "$M" ] && ok "A1 MANIFEST generado con nombres hostiles" || bad "A1 sin MANIFEST" "$(cat "$T/p9.out")"
hashes "$M" >"$T/h.txt"
NH="$(cd "$base" && find . -type f ! -name MANIFEST.txt ! -path './lynis-run/*' ! -path './.gnupg/*' -print0 | tr -cd '\0' | wc -c)"
NL="$(grep -c '' "$T/h.txt")"
# una entrada por archivo: el archivo con salto de línea ocupa 1 entrada lógica (sha256sum escapa \n como \\n)
[ "$NL" -eq "$NH" ] && [ "$NH" -eq 7 ] && ok "A2 una línea de hash por cada uno de los 7 archivos (incl. backslash, salto, tab, guion)" || bad "A2 conteo de hashes" "lineas=$NL archivos=$NH"
( cd "$base" && sha256sum -c "$T/h.txt" >"$T/c.out" 2>&1 ) && ok "A3 sha256sum -c verifica TODOS (incluye backslash y salto de línea en el nombre)" || bad "A3 sha256sum -c falla con nombres hostiles" "$(cat "$T/c.out")"
printf 'alterado\n' >>"$base/back\\slash.txt"
( cd "$base" && sha256sum -c "$T/h.txt" >/dev/null 2>&1 ) && bad "A4 control: alterar el archivo con backslash debe fallar" || ok "A4 control: alterar el archivo con backslash rompe sha256sum -c"
printf 'e\n' >"$base/sal"$'\n'"to.txt"; printf 'b2\n' >"$base/con espacio.txt"
( cd "$base" && sha256sum -c "$T/h.txt" 2>&1 | grep -c FAILED ) | grep -q '^[12]$' && ok "A5 control: alterar archivo con espacio se detecta (FAILED)" || bad "A5 control espacio"
grep -qE '(^|[ /])MANIFEST\.txt' "$T/h.txt" && bad "A6 el MANIFEST se lista a sí mismo" || ok "A6 el MANIFEST no se lista a sí mismo"
grep -qE 'lynis-run|\.gnupg' "$M" && bad "A7 el MANIFEST lista lynis-run/.gnupg" || ok "A7 el MANIFEST no lista lynis-run ni .gnupg"
for k in script version host fecha fecha_iso usuario_sistema operador autorizacion ticket pasos_sin_ejecutar sha256_script; do
  [ "$(mcount "$k" "$M")" -eq 1 ] && ok "A8 clave $k aparece exactamente 1 vez" || bad "A8 clave $k aparece $(mcount "$k" "$M") veces"
done

# ========== B. pedir_registro (ambos scripts) con entradas hostiles por terminal ==========
for who in root host; do
  if [ "$who" = root ]; then SRC="$ROOTSH"; else SRC="$HOSTSH"; fi
  PR="$T/pr-$who.sh"; sed -n '/^pedir_registro() {/,/^}/p' "$SRC" >"$PR"
  [ -s "$PR" ] && ok "B0[$who] extraída pedir_registro" || { bad "B0[$who] no existe pedir_registro"; continue; }
  if [ "$who" = root ]; then
    cat >"$T/run-$who.sh" <<'EOF'
ASSUME_YES="$1"; OPERADOR=""; AUTORIZACION=""; TICKET=""
. "$2"; pedir_registro
{ printf 'O=[%s]\nA=[%s]\nT=[%s]\n' "$OPERADOR" "$AUTORIZACION" "$TICKET"; } >"$3"
EOF
  else
    cat >"$T/run-$who.sh" <<'EOF'
ASSUME_YES="$1"; OPERADOR=""; AUTORIZACION=""; TICKET=""
HAVE_TTY_INPUT=0; if { exec 3</dev/tty; } 2>/dev/null; then HAVE_TTY_INPUT=1; fi
prompt_read() { local __var="$1" __default="${2:-}"; if [ "$ASSUME_YES" -eq 0 ] && [ "$HAVE_TTY_INPUT" -eq 1 ]; then IFS= read -r "$__var" <&3 && return 0; fi; printf -v "$__var" '%s' "$__default"; return 1; }
. "$2"; pedir_registro
{ printf 'O=[%s]\nA=[%s]\nT=[%s]\n' "$OPERADOR" "$AUTORIZACION" "$TICKET"; } >"$3"
EOF
  fi
  # B1: caracteres de control (ESC, 0x01, 0x0b, 0x0c) dentro de los valores: se eliminan
  rm -f "$T/o1"; printf 'Ana\x1b[31m\x01\x0bX\nAUT\x0c-1\nTK\x7f9\nsi\n' | timeout 30 script -qec "bash $T/run-$who.sh 0 $PR $T/o1" /dev/null >/dev/null 2>&1
  got="$(cat "$T/o1" 2>/dev/null)"
  if [ "$(printf '%s' "$got" | tr -d '\n' | LC_ALL=C tr -d '[:print:]' | wc -c)" -eq 0 ] && [ "$(printf '%s\n' "$got" | grep -c '^[OAT]=\[')" -eq 3 ] && printf '%s' "$got" | grep -q '^O=\[Ana\[31mX\]'; then
    ok "B1[$who] caracteres de control (ESC, 0x01, 0x0b, 0x0c, DEL) se eliminan; quedan 3 líneas imprimibles"
  else bad "B1[$who] control chars" "$(printf '%s' "$got" | od -c | head -5)"; fi
  # B2: texto con '\n' literal, '=' y apariencia de clave: queda en UNA línea (no puede fabricar una línea real de clave)
  rm -f "$T/o2"; printf 'x\\nticket=FALSO\nA=1 ticket=OTRO\nreal\nsi\n' | timeout 30 script -qec "bash $T/run-$who.sh 0 $PR $T/o2" /dev/null >/dev/null 2>&1
  [ "$(grep -c '' "$T/o2" 2>/dev/null)" -eq 3 ] && ok "B2[$who] valores con '\\n' literal y 'ticket=' siguen en una sola línea cada uno (3 líneas)" || bad "B2[$who] líneas" "$(cat "$T/o2" 2>/dev/null)"
  # B3: backslash se conserva literal (read -r)
  rm -f "$T/o3"; printf 'a\\b\nc\\\\d\ne\nsi\n' | timeout 30 script -qec "bash $T/run-$who.sh 0 $PR $T/o3" /dev/null >/dev/null 2>&1
  [ "$(sed -n 1p "$T/o3" 2>/dev/null)" = 'O=[a\b]' ] && ok "B3[$who] backslash literal conservado" || bad "B3[$who] backslash" "$(cat "$T/o3" 2>/dev/null)"
  # B4: solo espacios = no registrada
  rm -f "$T/o4"; printf '   \n\t \n  \nsi\n' | timeout 30 script -qec "bash $T/run-$who.sh 0 $PR $T/o4" /dev/null >/dev/null 2>&1
  [ "$(cat "$T/o4" 2>/dev/null)" = "O=[$NR]
A=[$NR]
T=[$NR]" ] && ok "B4[$who] valores solo-espacios -> 'no registrada'" || bad "B4[$who] solo espacios" "$(cat "$T/o4" 2>/dev/null)"
  # B5: sin terminal y sin -y: no pregunta, no cuelga
  rm -f "$T/o5"; timeout 20 bash "$T/run-$who.sh" 0 "$PR" "$T/o5" </dev/null >/dev/null 2>&1 </dev/null; rc=$?
  if [ "$who" = root ]; then
    [ "$rc" -eq 0 ] && [ "$(sed -n 1p "$T/o5" 2>/dev/null)" = "O=[$NR]" ] && ok "B5[$who] sin terminal: 'no registrada', rc=0" || bad "B5[$who] sin terminal" "rc=$rc"
  else
    # sin /dev/tty accesible (setsid) para host-linux
    rm -f "$T/o5"; setsid -w timeout 20 bash "$T/run-$who.sh" 0 "$PR" "$T/o5" </dev/null >/dev/null 2>&1; rc=$?
    [ "$rc" -eq 0 ] && [ "$(sed -n 1p "$T/o5" 2>/dev/null)" = "O=[$NR]" ] && ok "B5[$who] sin terminal (setsid): 'no registrada', rc=0" || bad "B5[$who] sin terminal" "rc=$rc $(cat "$T/o5" 2>/dev/null)"
  fi
  # B6: -y con terminal: ignora lo que se teclee
  rm -f "$T/o6"; printf 'NO\nNO\nNO\nsi\n' | timeout 30 script -qec "bash $T/run-$who.sh 1 $PR $T/o6" /dev/null >/dev/null 2>&1
  [ "$(sed -n 1p "$T/o6" 2>/dev/null)" = "O=[$NR]" ] && ok "B6[$who] -y con terminal no pregunta" || bad "B6[$who] -y" "$(cat "$T/o6" 2>/dev/null)"
  # B7: control negativo: respuesta 'no' NO termina el bucle (si no volviera a preguntar, el segundo juego no se leería)
  rm -f "$T/o7"; printf 'M\nM\nM\nno\nB\nB\nB\nsi\n' | timeout 30 script -qec "bash $T/run-$who.sh 0 $PR $T/o7" /dev/null >/dev/null 2>&1
  [ "$(sed -n 1p "$T/o7" 2>/dev/null)" = "O=[B]" ] && ok "B7[$who] 'no' vuelve a preguntar (queda la corrección)" || bad "B7[$who] corrección" "$(cat "$T/o7" 2>/dev/null)"
done

# ========== C. host-linux: corrida real simulada, paquete extraído, verificación independiente ==========
FH="$T/home"; mkdir -p "$FH"
corre() { # <nombre> <env-extra> <modo sin|tty> [entrada]
  local out="$FH/$1"; rm -rf "$out" "$out.tar.gz"
  if [ "$3" = tty ]; then
    ( cd "$FH" && printf '%b' "$4" | env -u SUDO_USER USER=qa-noexiste HOME="$FH" $2 timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $out --skip-lynis --sin-internet --no-send" /dev/null >"$T/c-$1.out" 2>&1 )
  else
    ( cd "$FH" && env -u SUDO_USER USER=qa-noexiste HOME="$FH" $2 timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$out" --skip-lynis --sin-internet </dev/null >"$T/c-$1.out" 2>&1 )
  fi
  CRC=$?; CTAR="$out.tar.gz"
}
verifica_paquete() { # <etiqueta> <tarball>
  local et="$1" tb="$2" x="$T/x-$1"; rm -rf "$x"; mkdir -p "$x"; tar -xzf "$tb" -C "$x" 2>/dev/null
  local mf; mf="$(find "$x" -name MANIFEST.txt | head -1)"; [ -n "$mf" ] || { bad "$et: el paquete no trae MANIFEST.txt"; return 1; }
  local dir; dir="$(dirname "$mf")"
  hashes "$mf" >"$x.h"
  local nf nh; nf="$(cd "$dir" && find . -type f ! -name MANIFEST.txt | wc -l)"; nh="$(grep -c '' "$x.h")"
  [ "$nh" -gt 0 ] && [ "$nh" -eq "$nf" ] && ok "$et: un sha256 por cada archivo del paquete ($nh de $nf)" || bad "$et: hashes vs archivos" "hashes=$nh archivos=$nf"
  if ( cd "$dir" && sha256sum -c "$x.h" >"$x.c" 2>&1 ); then ok "$et: sha256sum -c verifica TODOS los archivos del paquete extraído"
  else bad "$et: sha256sum -c falla en el paquete real" "$(grep -v ': OK$' "$x.c" | head -8)"; fi
  grep -qE '(^|[ /])MANIFEST\.txt' "$x.h" && bad "$et: el MANIFEST se lista a sí mismo" || ok "$et: el MANIFEST no se lista a sí mismo"
  grep -qE 'lynis-run|\.gnupg' "$mf" && bad "$et: lista lynis-run/.gnupg" || ok "$et: sin lynis-run/.gnupg"
  # control: alterar un archivo del paquete debe romper
  local f; f="$(cd "$dir" && find . -type f ! -name MANIFEST.txt | head -1)"
  printf 'x\n' >>"$dir/$f"
  ( cd "$dir" && sha256sum -c "$x.h" >/dev/null 2>&1 ) && bad "$et: control: alterar $f debe romper la verificación" || ok "$et: control: alterar un archivo rompe la verificación"
  for k in script version host fecha fecha_iso usuario_sistema operador autorizacion ticket sha256_script; do
    [ "$(mcount "$k" "$mf")" -eq 1 ] || bad "$et: clave $k aparece $(mcount "$k" "$mf") veces (debe ser 1)"
  done
  # cabecera: todas las líneas key=value, sin líneas ajenas
  cabecera "$mf" | grep -vqE '^[a-z0-9_]+=.*$|^sha256_archivos:$' && bad "$et: cabecera con líneas que no son clave=valor" "$(cabecera "$mf" | grep -vE '^[a-z0-9_]+=|^sha256_archivos:$')" || ok "$et: cabecera solo clave=valor"
  MFX="$mf"
}
corre c1 "" sin
if [ -f "$CTAR" ]; then
  ok "C1 host-linux -y sin terminal: genera paquete (rc=$CRC)"
  verifica_paquete "C1" "$CTAR" && {
    [ "$(mget operador "$MFX")" = "$NR" ] && [ "$(mget ticket "$MFX")" = "$NR" ] && [ "$(mget autorizacion "$MFX")" = "$NR" ] && ok "C1 -y: operador/autorizacion/ticket = 'no registrada'" || bad "C1 -y campos"
    fi_="$(mget fecha_iso "$MFX")"; printf '%s' "$fi_" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' && ok "C1 fecha_iso UTC ($fi_)" || bad "C1 fecha_iso" "$fi_"
    # la hora del MANIFEST debe ser realmente UTC: cercana a `date -u` (tolerancia 1 día)
    ts_m="$(date -u -d "$fi_" +%s 2>/dev/null || echo 0)"; ts_n="$(date -u +%s)"; d=$((ts_n-ts_m)); [ "${d#-}" -lt 86400 ] && ok "C1 fecha_iso es hora UTC real (|delta|=${d#-}s < 1 día)" || bad "C1 fecha_iso no es UTC real" "delta=$d"
  }
else bad "C1 host-linux -y: no produjo paquete" "rc=$CRC $(tail -5 "$T/c-c1.out")"; fi

# C2: como se usa de verdad: bajo sudo (SUDO_USER definido y no root) el script escribe al log DESPUÉS de crear el MANIFEST
# (ownership); el MANIFEST debe seguir verificando el paquete.
rm -rf "$FH/c2" "$FH/c2.tar.gz"
( cd "$FH" && env USER=qa-noexiste SUDO_USER=qa-noexiste HOME="$FH" timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$FH/c2" --skip-lynis --sin-internet </dev/null >"$T/c-c2.out" 2>&1 ); CRC=$?
if [ -f "$FH/c2.tar.gz" ]; then
  verifica_paquete "C2(sudo simulado)" "$FH/c2.tar.gz"
else bad "C2 (sudo simulado) no produjo paquete" "rc=$CRC $(tail -5 "$T/c-c2.out")"; fi

# C3: con terminal, datos y confirmación
corre c3 "" tty 'si\nCarla Ruiz\nAUT-5\nTK-55\nsi\n'
if [ -f "$CTAR" ]; then
  verifica_paquete "C3" "$CTAR" && { [ "$(mget operador "$MFX")" = "Carla Ruiz" ] && [ "$(mget autorizacion "$MFX")" = "AUT-5" ] && [ "$(mget ticket "$MFX")" = "TK-55" ] && ok "C3 con terminal: valores en el MANIFEST" || bad "C3 valores" "$(cabecera "$MFX" | sed -n '/operador/,/ticket/p')"; }
else bad "C3 no produjo paquete" "rc=$CRC $(tail -5 "$T/c-c3.out")"; fi

# C4: valores con control chars y backslash por terminal real -> MANIFEST sin líneas falsas
corre c4 "" tty 'si\nEvil\\x1b[2J\\x01\\\\n\nAUT\nTK=\nsi\n'
if [ -f "$CTAR" ]; then
  verifica_paquete "C4" "$CTAR" && {
    n_ctl="$(cabecera "$MFX" | LC_ALL=C tr -d '\n' | LC_ALL=C tr -d '[:print:]' | wc -c)"
    [ "$n_ctl" -eq 0 ] && ok "C4 cabecera del MANIFEST sin caracteres de control" || bad "C4 control chars en MANIFEST" "$(cabecera "$MFX" | od -c | head -5)"
  }
else bad "C4 no produjo paquete" "rc=$CRC $(tail -5 "$T/c-c4.out")"; fi

# ========== D. root-acceso: corrida real simulada (si arranca) ==========
RB="$T/rb"; mkdir -p "$RB"
( cd "$RB" && env -u SUDO_USER timeout 500 setsid -w unshare -Ur bash "$ROOTSH" -y --all -o "$RB" </dev/null >"$T/d.out" 2>&1 ); DRC=$?
RT="$(find "$RB" -maxdepth 1 -name 'auditoria-root-*.tar.gz' | head -1)"
if [ -n "$RT" ]; then
  ok "D1 root-acceso real simulada: genera paquete (rc=$DRC) $(basename "$RT")"
  printf '%s' "$(basename "$RT")" | grep -qE -- '-[0-9]{8}T[0-9]{6}Z\.tar\.gz$' && ok "D1 nombre del paquete con marca UTC AAAAMMDDTHHMMSSZ" || bad "D1 nombre del paquete" "$(basename "$RT")"
  verifica_paquete "D1" "$RT"
else bad "D1 root-acceso real simulada: sin paquete" "rc=$DRC $(tail -6 "$T/d.out")"; fi

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
