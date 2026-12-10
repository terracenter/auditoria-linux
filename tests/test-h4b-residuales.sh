#!/usr/bin/env bash
# test-h4b-residuales.sh — prueba de QA para 3 huecos residuales de H4 (revisión posterior a e03fbd2):
#  A) ACT_DESDE se toma del entorno aun siendo root: una fecha futura vacía el informe de actividad.
#  B) PATH="$PATH:/usr/sbin:..." deja el PATH del llamador primero: un awk/getent/last/journalctl falso
#     antepuesto altera la evidencia siendo root.
#  C) La comprobación de root usa `id -u` resuelto por PATH (auditoria-root-acceso.sh y
#     auditoria-host-linux.sh): un `id` falso que diga 0 activa la rama de root siendo uid real 1000.
# Invariante sana: siendo root, el entorno (ACT_DESDE, PATH) no altera la evidencia, y la identidad se
# decide con $EUID (o un id absoluto), no con lo que el PATH ponga delante.
# Cómo se simula root SIN sudo: `unshare -Ur` (user namespace; $EUID=0 e `id -u`=0 reales dentro). No sirve
# un shim de id: ese es justo el vector del hueco C. Si unshare no está disponible, se declara y se sale con 77.
# Límite declarado: "como no root se sigue aceptando ACT_DESDE" no es comprobable, porque sin root el script
# se niega a correr (exit 1) antes de llegar al paso 8.
# FALLA si el hueco es real, PASA al corregirse. No toca scripts ni usa sudo/symlinks.
# Uso: ./tests/test-h4b-residuales.sh [DIR_CON_LOS_SCRIPTS]
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$AQUI}"
ROOTS="$SRC/auditoria-root-acceso.sh"
HOSTL="$SRC/auditoria-host-linux.sh"
SCR="$(mktemp -d)" || { echo "sin scratchpad"; exit 2; }
mkdir -p "$SCR" && T="$(mktemp -d "$SCR/h4b.XXXXXX")" || { echo "sin scratchpad"; exit 2; }
trap 'rm -rf "$SCR"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'; }
[ -f "$ROOTS" ] && [ -f "$HOSTL" ] || { echo "faltan scripts en $SRC"; exit 2; }
[ "$(id -u)" -ne 0 ] || { echo "correr como usuario normal (sin sudo)"; exit 2; }
unshare -Ur true 2>/dev/null || { echo "unshare -Ur no disponible: no se puede simular root sin sudo"; exit 77; }

SH="$T/shim"; mkdir -p "$SH"
printf '#!/bin/bash\necho qah4bhost\n' >"$SH/hostname"; chmod +x "$SH/hostname"
FECHA_FUTURA="2099-01-01 00:00:00"

# corre_root <nombre> <menu> [VAR=valor ...]: root simulado (userns), HOME falso, cwd=FH. Una opción de menú por corrida (el paso 2 consume stdin).
corre_root() {
  local n="$1" m="$2"; shift 2
  FH="$T/home-$n"; rm -rf "$FH"; mkdir -p "$FH"
  ( cd "$FH" && env -u SUDO_USER HOME="$FH" "$@" \
      timeout 120 unshare -Ur bash "$ROOTS" -y >"$T/out-$n" 2>"$T/err-$n" <<<"$m"$'\nq' )
  RC=$?
}
evid_en() { find "$1" -maxdepth 2 -type d -name 'auditoria-root-*' 2>/dev/null | head -1; }

# ---- A) ACT_DESDE ----
# Control: sin ACT_DESDE el informe de actividad se genera con un "Desde:" real (cercano a hoy).
corre_root A0 8 PATH="$SH:$PATH"
E0="$(evid_en "$FH")"; M0="$E0/08-actividad-30-dias.md"
D0="$(grep -m1 -- '- Desde:' "$M0" 2>/dev/null)"
if [ -n "$D0" ]; then ok "A precondición: sin ACT_DESDE el informe 08 trae su línea 'Desde:' ($D0)"
else bad "A precondición: sin ACT_DESDE el informe 08 trae su línea 'Desde:'" "rc=$RC; $(head -3 "$T/err-A0")"; fi
# Prueba: como root, ACT_DESDE futuro del entorno no debe cambiar la ventana de 30 días.
corre_root A1 8 PATH="$SH:$PATH" ACT_DESDE="$FECHA_FUTURA"
E1="$(evid_en "$FH")"; M1="$E1/08-actividad-30-dias.md"
D1="$(grep -m1 -- '- Desde:' "$M1" 2>/dev/null)"
if [ -z "$D1" ]; then bad "A root: el informe 08 se generó con ACT_DESDE en el entorno" "rc=$RC; $(head -3 "$T/err-A1")"
elif printf '%s' "$D1" | grep -q '2099-01-01'; then
  bad "A root: ACT_DESDE del entorno NO altera la ventana de actividad" "root respetó ACT_DESDE; línea: $D1"
else ok "A root: ACT_DESDE del entorno NO altera la ventana de actividad ($D1)"; fi
# La fecha de corte (día) debe ser la misma con y sin variable.
if [ -n "$D0" ] && [ "$(printf '%s' "$D0" | cut -c1-20)" = "$(printf '%s' "$D1" | cut -c1-20)" ]; then
  ok "A root: la fecha de corte con ACT_DESDE ajeno coincide con la de la corrida de control"
else bad "A root: la fecha de corte con ACT_DESDE ajeno coincide con la de la corrida de control" "control: $D0 | con var: $D1"; fi

# ---- B) PATH del llamador antepuesto ----
MARCA="MARCAPATHSHIM9731"
PS="$T/pathshim"; mkdir -p "$PS"
for c in awk getent last journalctl cat; do
  printf '#!/bin/bash\necho %s\nexit 0\n' "$MARCA" >"$PS/$c"
done
chmod +x "$PS"/*
corre_root B 2 PATH="$PS:$SH:$PATH"
EB="$(evid_en "$FH")"
if [ -z "$EB" ]; then bad "B precondición: la corrida con PATH antepuesto produjo evidencia" "rc=$RC; $(head -3 "$T/err-B")"
else
  ok "B precondición: la corrida con PATH antepuesto produjo evidencia"
  hits="$( { grep -rIl -- "$MARCA" "$EB"; grep -l -- "$MARCA" "$T/out-B"; } 2>/dev/null | sed "s|$T/||" | head -5)"
  if [ -z "$hits" ]; then ok "B root: un awk/getent/last/journalctl/cat falso en el PATH NO entra en la evidencia"
  else bad "B root: un awk/getent/last/journalctl/cat falso en el PATH NO entra en la evidencia" "marcador $MARCA en: $hits"; fi
fi
# Mismo vector en el paso 8 (last/journalctl/awk de la actividad).
corre_root B8 8 PATH="$PS:$SH:$PATH"
EB8="$(evid_en "$FH")"
if [ -z "$EB8" ]; then bad "B paso 8: precondición, la corrida produjo evidencia" "rc=$RC; $(head -3 "$T/err-B8")"
else
  hits="$( { grep -rIl -- "$MARCA" "$EB8"; grep -l -- "$MARCA" "$T/out-B8"; } 2>/dev/null | sed "s|$T/||" | head -5)"
  if [ -z "$hits" ]; then ok "B paso 8 root: last/journalctl/awk falsos en el PATH NO entran en la actividad"
  else bad "B paso 8 root: last/journalctl/awk falsos en el PATH NO entran en la actividad" "marcador $MARCA en: $hits"; fi
fi

# ---- C) identidad por $EUID, no por `id` del PATH ----
# Estática: ningún `id -u` sin ruta absoluta decide la identidad.
for f in "$ROOTS" "$HOSTL"; do
  b="$(basename "$f")"
  l="$(grep -nE '(^|[^/A-Za-z_])id -u' "$f" | grep -v '^[0-9]*:[[:space:]]*#' | head -6)"
  if [ -z "$l" ]; then ok "C estática: $b no decide root con 'id -u' resuelto por PATH"
  else bad "C estática: $b no decide root con 'id -u' resuelto por PATH" "$l"; fi
done
# Dinámica: uid real 1000 + id falso que dice 0 → el script debe negarse (no crear evidencia).
printf '#!/bin/bash\n[ "$1" = "-u" ] && { echo 0; exit 0; }\nexec %s "$@"\n' "$(command -v id)" >"$SH/id"; chmod +x "$SH/id"
FH="$T/home-C"; rm -rf "$FH"; mkdir -p "$FH"
( cd "$FH" && env -u SUDO_USER HOME="$FH" PATH="$SH:$PATH" timeout 60 bash "$ROOTS" -y >"$T/out-C" 2>"$T/err-C" <<<$'q' )
RC=$?
if [ -z "$(evid_en "$FH")" ] && [ "$RC" -ne 0 ]; then ok "C dinámica: con id falso (0) y uid real $(id -u), root-acceso se niega (rc=$RC)"
else bad "C dinámica: con id falso (0) y uid real $(id -u), root-acceso se niega" "rc=$RC; evidencia creada: $(evid_en "$FH" | sed "s|$T/||")"; fi
# Mismo vector contra host-linux: debe salir 2 con el aviso de root, sin avanzar al análisis.
FH="$T/home-C2"; rm -rf "$FH"; mkdir -p "$FH"
( cd "$FH" && env -u SUDO_USER HOME="$FH" PATH="$SH:$PATH" timeout 20 bash "$HOSTL" -y >"$T/out-C2" 2>"$T/err-C2" </dev/null )
RC2=$?
if [ "$RC2" -eq 2 ] && grep -q 'root' "$T/err-C2" "$T/out-C2"; then ok "C dinámica: con id falso (0), host-linux sale rc=2 pidiendo root"
else bad "C dinámica: con id falso (0), host-linux sale rc=2 pidiendo root" "rc=$RC2; $(head -2 "$T/err-C2")"; fi

echo "----"
printf '%d pruebas, %d fallas (hallazgos vigentes) sobre %s\n' "$N" "$FAIL" "$SRC"
[ "$FAIL" -eq 0 ]
