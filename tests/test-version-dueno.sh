#!/usr/bin/env bash
# test-version-dueno.sh — auditoria-root-acceso.sh: (1) --version imprime X.Y.Z, sale con 0 y no
# ejecuta pasos ni pide aceptación; (2) una corrida arranca mostrando la versión; (3) devolver_dueno
# entrega la evidencia y el paquete (.tar.gz/.sha256) a SUDO_USER solo si corre como root con
# SUDO_USER distinto de root; (4) el texto final de empaquetado no manda a usar sudo chown.
# Sin sudo: id y chown son funciones simuladas que registran sus argumentos; nada cambia de dueño.
# No requiere root ni red.
# Uso: ./tests/test-version-dueno.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTSH="$AQUI/auditoria-root-acceso.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
tiene() { printf '%s' "$1" | awk -v p="$2" 'index($0,p){f=1} END{exit !f}'; }
linea() { printf '%s\n' "$1" | awk -v l="$2" '$0==l{f=1} END{exit !f}'; }

# --- 1. --version: una línea X.Y.Z, rc 0, sin pasos ni aviso ni pregunta ---
V_OUT="$(env -u SUDO_USER bash "$ROOTSH" --version </dev/null 2>&1)"; V_RC=$?
V_NUM="$(printf '%s\n' "$V_OUT" | sed -nE 's/^auditoria-root-acceso\.sh ([0-9]+\.[0-9]+\.[0-9]+)$/\1/p')"
V_LINEAS="$(printf '%s\n' "$V_OUT" | awk 'NF{n++} END{print n+0}')"
if [ "$V_RC" -eq 0 ]; then ok "--version: sale con código 0"; else bad "--version: rc=$V_RC"; fi
if [ -n "$V_NUM" ]; then ok "--version: imprime versión X.Y.Z ($V_NUM)"; else bad "--version: no imprime X.Y.Z ($V_OUT)"; fi
if [ "$V_LINEAS" -eq 1 ]; then ok "--version: imprime una sola línea"; else bad "--version: $V_LINEAS líneas"; fi
if ! tiene "$V_OUT" 'Aviso de responsabilidad' && ! tiene "$V_OUT" 'Escriba si' && ! tiene "$V_OUT" '[1/9]'; then
  ok "--version: no muestra aviso, no pide aceptación ni ejecuta pasos"
else bad "--version: ejecutó aviso, pregunta o pasos"; fi
V2_OUT="$(env -u SUDO_USER bash "$ROOTSH" -V </dev/null 2>&1)"
if [ "$V2_OUT" = "$V_OUT" ]; then ok "-V es equivalente a --version"; else bad "-V difiere de --version"; fi

# --- 2. una corrida arranca mostrando la versión (unshare -Ur: simula root sin sudo; $EUID=0 real) ---
mkdir -p "$T/corrida"
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }
C_OUT="$(printf '1\nq\n' | env -u SUDO_USER timeout 120 unshare -Ur bash "$ROOTSH" -y -o "$T/corrida" 2>&1)"
if [ -n "$V_NUM" ] && tiene "$C_OUT" "auditoria-root-acceso.sh versión $V_NUM"; then
  ok "corrida: la salida de arranque contiene la versión"
else bad "corrida: la salida de arranque no contiene la versión $V_NUM"; fi
if [ -n "$V_NUM" ] && tiene "$C_OUT" "· v$V_NUM ·"; then
  ok "corrida: el encabezado del menú contiene la versión"
else bad "corrida: el encabezado del menú no contiene la versión $V_NUM"; fi
if tiene "$C_OUT" '[1/9] terminado'; then ok "corrida: el paso 1 se ejecutó antes de salir"
else bad "corrida: el paso 1 no llegó a ejecutarse"; fi

# --- 3. devolver_dueno: chown a SUDO_USER solo como root con SUDO_USER no root ---
DV="$T/devolver.sh"; sed -n '/^devolver_dueno() {/,/^}/p' "$ROOTSH" >"$DV"
if [ -s "$DV" ]; then ok "extraída devolver_dueno del script"; else bad "no se encontró devolver_dueno en el script"; fi

# prueba_dv UID SUDO_USER: corre devolver_dueno con id y chown simulados; deja el registro en DV_LOG
prueba_dv() {
  local uid="$1" su="$2" d; d="$(mktemp -d "$T/dv.XXXX")"
  local base="$d/out/auditoria-root-host-20260101-000000"
  mkdir -p "$base"; echo x >"$base/dato"; echo x >"$base.tar.gz"; echo x >"$base.tar.gz.sha256"
  local log="$d/registro"; : >"$log"
  # EUID es de solo lectura: el "root" de devolver_dueno se simula con unshare -Ur ($EUID=0 real); "no root" corre normal.
  cat >"$d/run.sh" <<'RUNEOF'
id()    { if [ "${1:-}" = "-u" ]; then echo "$UID_SIM"; else echo "grupo-$2"; fi; }
chown() { printf 'chown %s\n' "$*" >>"$LOG"; return 0; }
OUT_BASE="$D_OUT"; HOST=host; TS=20260101-000000; EVID="$OUT_BASE/auditoria-root-$HOST-$TS"
if [ -n "$SU" ]; then SUDO_USER="$SU"; export SUDO_USER; else unset SUDO_USER; fi
. "$DV"
devolver_dueno
RUNEOF
  if [ "$uid" = 0 ]; then
    UID_SIM="$uid" LOG="$log" D_OUT="$d/out" SU="$su" DV="$DV" unshare -Ur bash "$d/run.sh"
  else
    UID_SIM="$uid" LOG="$log" D_OUT="$d/out" SU="$su" DV="$DV" bash "$d/run.sh"
  fi
  DV_RC=$?
  DV_LOG="$(cat "$log")"
  DV_BASE="$base"
}

prueba_dv 0 alice
linea "$DV_LOG" "chown -R alice:grupo-alice $DV_BASE" \
  && ok "root+alice: chown -R a alice sobre la carpeta de evidencia" \
  || bad "root+alice: falta chown -R alice sobre la carpeta de evidencia (registro: $DV_LOG)"
linea "$DV_LOG" "chown alice:grupo-alice $DV_BASE.tar.gz" \
  && ok "root+alice: chown a alice sobre el .tar.gz" \
  || bad "root+alice: falta chown a alice sobre el .tar.gz"
linea "$DV_LOG" "chown alice:grupo-alice $DV_BASE.tar.gz.sha256" \
  && ok "root+alice: chown a alice sobre el .sha256" \
  || bad "root+alice: falta chown a alice sobre el .sha256"
[ "$DV_RC" -eq 0 ] && ok "root+alice: devolver_dueno termina con 0" || bad "root+alice: rc=$DV_RC"

prueba_dv 0 ""
[ -z "$DV_LOG" ] && ok "root sin SUDO_USER: no llama chown" || bad "root sin SUDO_USER llamó chown: $DV_LOG"
prueba_dv 0 root
[ -z "$DV_LOG" ] && ok "root con SUDO_USER=root: no llama chown" || bad "SUDO_USER=root llamó chown: $DV_LOG"
prueba_dv 1000 alice
[ -z "$DV_LOG" ] && ok "no root (uid 1000) con SUDO_USER=alice: no llama chown" || bad "no root llamó chown: $DV_LOG"

# --- 4. el texto final de empaquetado no manda a usar sudo chown ---
PS="$T/paso9.sh"; sed -n '/^paso_09_empaquetar() {/,/^}/p' "$ROOTSH" >"$PS"
P_DIR="$T/p9"; P_BASE="$P_DIR/out/auditoria-root-host-20260101-000000"
mkdir -p "$P_BASE"; echo x >"$P_BASE/dato"
P_OUT="$(
  OUT_BASE="$P_DIR/out"; HOST=host; TS=20260101-000000; EVID="$P_BASE"; VERSION="${V_NUM:-0.0.0}"
  declare -A ESTADO=([1]=ok [2]=ok [3]=ok [4]=ok [5]=ok [6]=ok [7]=ok [8]=ok)
  say() { printf '%s\n' "$*"; }
  devolver_dueno() { :; }
  . "$PS"
  paso_09_empaquetar 2>&1
)"
if tiene "$P_OUT" "Paquete: $P_BASE.tar.gz"; then ok "empaquetado: el paso imprime el paquete (la comprobación siguiente no es vacía)"
else bad "empaquetado: el paso no llegó a imprimir el paquete ($P_OUT)"; fi
if tiene "$P_OUT" 'chown'; then bad "empaquetado: el texto final menciona chown"; else ok "empaquetado: el texto final no menciona chown"; fi
if tiene "$P_OUT" 'sudo'; then bad "empaquetado: el texto final menciona sudo"; else ok "empaquetado: el texto final no menciona sudo"; fi
if awk '/sudo chown/{f=1} END{exit !f}' "$ROOTSH"; then bad "script: aparece 'sudo chown' en algún texto"
else ok "script: no aparece 'sudo chown' en ningún texto"; fi

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
