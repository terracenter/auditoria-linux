#!/usr/bin/env bash
# qa-h6-sellado.sh — QA independiente (Mandato 21), intento 2 de H6: sellado de consolidated.log.
# Escrito por QA. Root simulado con `unshare -Ur`, terminal simulada con `script` (pty), sin red ni sudo real.
# Cada prueba falla si la afirmación fuera falsa.
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTSH="$AQUI/auditoria-root-acceso.sh"; HOSTSH="$AQUI/auditoria-host-linux.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/qah6s.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible"; exit 77; }
command -v script >/dev/null || { echo "falta script"; exit 77; }
mget() { sed -n "s/^$1=//p" "$2" | head -1; }

# extrae el paquete y comprueba sha256sum -c del MANIFEST completo, con control negativo
verifica() { # nombre tar
  local nom="$1" tar="$2" d="$T/x-$1" m dir
  rm -rf "$d"; mkdir -p "$d"; tar -xzf "$tar" -C "$d" 2>/dev/null
  dir="$(find "$d" -mindepth 1 -maxdepth 1 -type d | head -1)"; m="$dir/MANIFEST.txt"
  [ -f "$m" ] || { bad "$nom sin MANIFEST.txt en el paquete"; return 1; }
  if ( cd "$dir" && sed -n '/^sha256_archivos:$/,$p' MANIFEST.txt | sed '1d' | sha256sum -c --quiet - >"$T/c-$nom" 2>&1 ); then
    ok "$nom sha256sum -c del paquete extraído: todos los hashes coinciden"
  else bad "$nom hashes del MANIFEST no coinciden con lo extraído" "$(head -4 "$T/c-$nom")"; fi
  local cp="$T/xn-$nom"; rm -rf "$cp"; cp -r "$dir" "$cp"
  local f; f="$(find "$cp" -type f ! -name MANIFEST.txt | head -1)"; printf 'x' >>"$f"
  if ( cd "$cp" && sed -n '/^sha256_archivos:$/,$p' MANIFEST.txt | sed '1d' | sha256sum -c --quiet - >/dev/null 2>&1 ); then
    bad "$nom control negativo: la verificación NO detecta un archivo alterado"
  else ok "$nom control negativo: alterar un archivo hace fallar la verificación"; fi
  LASTDIR="$dir"
}

H="$T/home"; mkdir -p "$H"

# ---------- S1: -y sin terminal, con SUDO_USER (caso real): sellado=si, último renglón del log, sin tee residual ----------
( cd "$H" && env USER=qa-noexiste SUDO_USER=qa-noexiste HOME="$H" timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$H/s1" --skip-lynis --sin-internet </dev/null >"$T/s1.out" 2>&1 ); RC=$?
if [ -f "$H/s1.tar.gz" ]; then
  verifica S1 "$H/s1.tar.gz" && {
    [ "$(mget log_consolidado_sellado "$LASTDIR/MANIFEST.txt")" = si ] && ok "S1 MANIFEST declara log_consolidado_sellado=si" || bad "S1 log_consolidado_sellado != si" "$(grep log_consolidado "$LASTDIR/MANIFEST.txt")"
    [ "$(grep -c '^log_consolidado_sellado=' "$LASTDIR/MANIFEST.txt")" = 1 ] && ok "S1 la clave aparece una sola vez" || bad "S1 clave repetida o ausente"
    L="$LASTDIR/logs/consolidated.log"
    tail -1 "$L" | grep -q 'Log sellado' && ok "S1 la última línea del log empaquetado es la del sello" || bad "S1 última línea del log no es el sello" "$(tail -2 "$L")"
    grep -q 'Paquete:' "$L" && bad "S1 el log contiene lo posterior al sello (debía salir solo por pantalla)" "$(grep -n 'Paquete:' "$L" | head -3)" || ok "S1 lo posterior al sello no entra al log"
    grep -q 'Log sellado' "$T/s1.out" && ok "S1 el aviso de sellado también sale por pantalla" || bad "S1 sin aviso de sellado en pantalla"
    grep -q '\.tar\.gz' "$T/s1.out" && ok "S1 el empaquetado posterior al sello sale por pantalla (no se pierde salida)" || bad "S1 se perdió la salida posterior al sello" "$(tail -4 "$T/s1.out")"
  }
else bad "S1 sin paquete" "rc=$RC $(tail -5 "$T/s1.out")"; fi
pgrep -f "tee -a $H/s1/logs/consolidated.log" >/dev/null && bad "S1 quedó un tee residual" "$(pgrep -af "tee -a $H/s1" | head -2)" || ok "S1 sin procesos tee residuales tras terminar"

# ---------- S2: tee que NO termina en 10 s -> sellado=no y aviso ----------
mkdir -p "$T/ft"; printf '#!/bin/bash\n/usr/bin/tee "$@"\nsleep 25\n' >"$T/ft/tee"; chmod +x "$T/ft/tee"
( cd "$H" && env -u SUDO_USER USER=qa-noexiste HOME="$H" PATH="$T/ft:$PATH" timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$H/s2" --skip-lynis --sin-internet </dev/null >"$T/s2.out" 2>&1 ); RC=$?
if [ -f "$H/s2.tar.gz" ]; then
  mkdir -p "$T/x-s2"; tar -xzf "$H/s2.tar.gz" -C "$T/x-s2"; M="$(find "$T/x-s2" -name MANIFEST.txt | head -1)"
  [ "$(mget log_consolidado_sellado "$M")" = no ] && ok "S2 tee lento: MANIFEST declara log_consolidado_sellado=no" || bad "S2 tee lento: sellado no es 'no'" "$(grep log_consolidado "$M")"
  grep -q 'no terminó de vaciarse' "$T/s2.out" && ok "S2 tee lento: aparece el aviso por pantalla" || bad "S2 tee lento: sin aviso" "$(tail -4 "$T/s2.out")"
else bad "S2 sin paquete" "rc=$RC $(tail -5 "$T/s2.out")"; fi

# ---------- S3: con terminal (pty), stdout al terminal, bajo SUDO_USER: MANIFEST verifica ----------
( cd "$H" && printf 'si\nOp Uno\nAUT-9\nTK-9\nsi\nn\nn\nn\n' | env SUDO_USER=qa-noexiste USER=qa-noexiste HOME="$H" timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $H/s3 --skip-lynis --sin-internet --no-send" /dev/null >"$T/s3.out" 2>&1 )
if [ -f "$H/s3.tar.gz" ]; then verifica S3 "$H/s3.tar.gz" && { [ "$(mget operador "$LASTDIR/MANIFEST.txt")" = "Op Uno" ] && ok "S3 pty: operador registrado" || bad "S3 pty: operador"; }
else bad "S3 pty sin paquete" "$(tail -5 "$T/s3.out")"; fi

# ---------- S4: el prompt final (¿Enviar reporte?) debe seguir leyendo del terminal aunque stdout sea un archivo/pipe ----------
# Regresión buscada: `exec 3>&1` reutiliza el fd 3 que prompt_read lee (/dev/tty).
( cd "$H" && printf 'si\nOp\nAut\nTk\nsi\nn\nn\nn\nn\nn\n' | env -u SUDO_USER USER=qa-noexiste HOME="$H" timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $H/s4 --skip-lynis --sin-internet > $T/s4.stdout 2>&1" /dev/null >/dev/null 2>&1 )
if grep -aq 'Enviar reporte ahora' "$T/s4.stdout"; then
  if grep -aqi 'read error\|Bad file descriptor' "$T/s4.stdout"; then
    bad "S4 con stdout redirigido el prompt final falla: el fd 3 del TTY fue pisado por exec 3>&1" "$(grep -ai 'read error\|Bad file descriptor' "$T/s4.stdout" | head -2 | cut -c1-200)"
  else ok "S4 con stdout redirigido el prompt final lee del terminal sin error"; fi
else bad "S4 no se llegó al prompt final" "$(tail -3 "$T/s4.stdout" | cut -c1-200)"; fi

# S4b: lo que el operador escribió debe quedar en el MANIFEST aunque stdout no sea el terminal (requisito H6: preguntas del script)
if [ -f "$H/s4.tar.gz" ]; then
  mkdir -p "$T/x-s4"; tar -xzf "$H/s4.tar.gz" -C "$T/x-s4"; M="$(find "$T/x-s4" -name MANIFEST.txt | head -1)"
  [ "$(mget operador "$M")" = Op ] && [ "$(mget autorizacion "$M")" = Aut ] && [ "$(mget ticket "$M")" = Tk ] \
    && ok "S4b stdout redirigido: operador/autorizacion/ticket tecleados llegan al MANIFEST" \
    || bad "S4b stdout redirigido: los datos tecleados se pierden y quedan como no registrada" "$(sed -n '/^operador=/p;/^autorizacion=/p;/^ticket=/p' "$M")"
else bad "S4b sin paquete"; fi

# ---------- S6: stdout a PIPE (| cat) con entrada por terminal: datos tecleados llegan y el pipeline termina (ningún fd heredado lo mantiene abierto) ----------
( cd "$H" && printf 'si\nOpP\nAutP\nTkP\nsi\nn\nn\nn\nn\nn\n' | env -u SUDO_USER USER=qa-noexiste HOME="$H" timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $H/s6 --skip-lynis --sin-internet | cat > $T/s6.stdout 2>&1" /dev/null >/dev/null 2>&1 ); RC=$?
if [ -f "$H/s6.tar.gz" ]; then
  [ "$RC" -ne 124 ] && ok "S6 stdout por pipe: el pipeline terminó (rc=$RC, sin colgarse por fds heredados)" || bad "S6 pipeline colgado (timeout)"
  mkdir -p "$T/x-s6"; tar -xzf "$H/s6.tar.gz" -C "$T/x-s6"; M="$(find "$T/x-s6" -name MANIFEST.txt | head -1)"
  [ "$(mget operador "$M")" = OpP ] && [ "$(mget autorizacion "$M")" = AutP ] && [ "$(mget ticket "$M")" = TkP ] && ok "S6 stdout por pipe: operador/autorizacion/ticket en el MANIFEST" || bad "S6 datos perdidos" "$(sed -n '/^operador=/p;/^autorizacion=/p;/^ticket=/p' "$M")"
  grep -aqi 'read error\|Bad file descriptor' "$T/s6.stdout" && bad "S6 hay errores de fd en la salida" "$(grep -ai 'read error\|Bad file' "$T/s6.stdout" | head -2)" || ok "S6 sin errores de fd en la salida"
else bad "S6 sin paquete" "rc=$RC $(tail -3 "$T/s6.stdout" | cut -c1-200)"; fi

# ---------- S7: -y sin terminal, SUDO_USER, stdout y stderr a pipe (| cat): MANIFEST verifica y termina ----------
( cd "$H" && env USER=qa-noexiste SUDO_USER=qa-noexiste HOME="$H" timeout 280 setsid -w unshare -Ur bash "$HOSTSH" -y -o "$H/s7" --skip-lynis --sin-internet </dev/null 2>&1 | cat >"$T/s7.out" )
if [ -f "$H/s7.tar.gz" ]; then verifica S7 "$H/s7.tar.gz" && { [ "$(mget log_consolidado_sellado "$LASTDIR/MANIFEST.txt")" = si ] && ok "S7 sellado=si con pipe" || bad "S7 sellado != si"; grep -q 'Log sellado' "$T/s7.out" && grep -q '\.tar\.gz' "$T/s7.out" && ok "S7 salida completa por el pipe (sello y empaquetado)" || bad "S7 salida incompleta" "$(tail -3 "$T/s7.out")"; }
else bad "S7 sin paquete" "$(tail -3 "$T/s7.out" | cut -c1-200)"; fi

# ---------- S8: solo stderr redirigido (2>archivo) con terminal: datos llegan ----------
( cd "$H" && printf 'si\nOpE\nAutE\nTkE\nsi\nn\nn\nn\nn\nn\n' | env -u SUDO_USER USER=qa-noexiste HOME="$H" timeout 280 script -qec "unshare -Ur bash $HOSTSH -o $H/s8 --skip-lynis --sin-internet 2>$T/s8.err" /dev/null >"$T/s8.out" 2>&1 )
if [ -f "$H/s8.tar.gz" ]; then
  mkdir -p "$T/x-s8"; tar -xzf "$H/s8.tar.gz" -C "$T/x-s8"; M="$(find "$T/x-s8" -name MANIFEST.txt | head -1)"
  [ "$(mget operador "$M")" = OpE ] && ok "S8 stderr redirigido: operador registrado" || bad "S8 operador perdido" "$(grep -a '^operador=' "$M")"
  grep -aqi 'read error\|Bad file descriptor' "$T/s8.out" "$T/s8.err" && bad "S8 errores de fd" || ok "S8 sin errores de fd"
else bad "S8 sin paquete" "$(tail -3 "$T/s8.out" | cut -c1-200)"; fi

# ---------- S5: root-acceso con SUDO_USER definido: el MANIFEST verifica ----------
RB="$T/rb5"; mkdir -p "$RB"
( cd "$RB" && env USER=qa-noexiste SUDO_USER=qa-noexiste HOME="$RB" timeout 500 setsid -w unshare -Ur bash "$ROOTSH" -y --all -o "$RB" </dev/null >"$T/s5.out" 2>&1 ); RC=$?
RT="$(find "$RB" -maxdepth 1 -name 'auditoria-root-*.tar.gz' | head -1)"
if [ -n "$RT" ]; then verifica S5 "$RT"
else bad "S5 root-acceso con SUDO_USER sin paquete" "rc=$RC $(tail -5 "$T/s5.out")"; fi

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
