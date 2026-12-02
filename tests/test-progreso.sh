#!/usr/bin/env bash
# test-progreso.sh — issue #1: auditoria-root-acceso.sh avisa al empezar y terminar cada paso
# (ejecutar_paso N) y lanza un latido cada 15 s solo en los pasos 7 y 8, sin dejar procesos
# huérfanos. Extrae ejecutar_paso y NOMBRES del script y usa pasos falsos. Sin root ni red.
# Uso: ./tests/test-progreso.sh   (variable SCRIPT=<ruta> para probar otra copia, p. ej. mutada)
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTSH="${SCRIPT:-$AQUI/auditoria-root-acceso.sh}"
T="$(mktemp -d)"; trap 'pkill -f "sleep $MARCA" 2>/dev/null; rm -rf "$T"' EXIT
MARCA="1.5$$"; FAIL=0; N=0
ok()   { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad()  { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# secuencia de palabras clave de una salida, en orden de aparición
seq_de() { printf '%s\n' "$1" | grep -Eo 'iniciando|salida del paso|sigue trabajando|terminado en' | tr '\n' ',' ; }

# --- 1. Extracción: función, NOMBRES y trap, tal cual están en el script ---
awk '/^NOMBRES=\(/{p=1} p{print} p&&/^\)/{exit}' "$ROOTSH" >"$T/nombres.sh"
awk '/^HB_PID=""/{p=1} p{print} p&&/^}/{exit}' "$ROOTSH" >"$T/func.sh"
check "se extrajo NOMBRES (10 entradas)" "[ \"\$(bash -c 'source $T/nombres.sh; echo \${#NOMBRES[@]}')\" = 10 ]"
check "se extrajo ejecutar_paso con su trap EXIT" "grep -q '^ejecutar_paso()' $T/func.sh && grep -q '^trap .*EXIT' $T/func.sh"

# Arnés: FUNCS falsos; 15 s -> 1.PID s solo en la copia (marca única para buscar huérfanos).
sed "s/sleep 15/sleep $MARCA/" "$T/func.sh" >"$T/func-rapida.sh"
cat >"$T/arnes.sh" <<EOS
source $T/nombres.sh
source $T/func-rapida.sh
for n in 1 2 3 4 5 6 7 8 9; do eval "fake_\$n() { echo '  (salida del paso \$n)'; sleep \"\\\${LENTO:-0}\"; }"; done
FUNCS=( "" fake_1 fake_2 fake_3 fake_4 fake_5 fake_6 fake_7 fake_8 fake_9 )
EOS
corre() { LENTO="${2:-0}" bash -c "source $T/arnes.sh; $1" 2>&1; }

# --- 2. Formato de inicio y fin ---
O1="$(corre 'ejecutar_paso 3' 0)"
check "inicio: [3/9] <nombre> ... iniciando (HH:MM:SS)" "printf '%s\n' \"\$O1\" | grep -Eq '^\[3/9\] SSH hardening \.\.\. iniciando \([0-9]{2}:[0-9]{2}:[0-9]{2}\)\$'"
check "fin: [3/9] terminado en Ns (HH:MM:SS)"          "printf '%s\n' \"\$O1\" | grep -Eq '^\[3/9\] terminado en [0-9]+s \([0-9]{2}:[0-9]{2}:[0-9]{2}\)\$'"
check "orden: iniciando, salida del paso, terminado"   "[ \"\$(seq_de \"\$O1\")\" = 'iniciando,salida del paso,terminado en,' ]"
O9="$(corre 'ejecutar_paso 9' 0)"
check "el N del aviso sigue al paso (9/9)"             "printf '%s\n' \"\$O9\" | grep -q '^\[9/9\] Empaquetar.*iniciando' && printf '%s\n' \"\$O9\" | grep -q '^\[9/9\] terminado'"
O2="$(corre 'ejecutar_paso 2' 2.3)"
check "la duración refleja el tiempo real (2-3s)"        "printf '%s\n' \"\$O2\" | grep -Eq '^\[2/9\] terminado en [23]s '"

# --- 3. Latido: solo en 7 y 8 ---
for p in 7 8; do
  OP="$(corre "ejecutar_paso $p" 2.3)"
  check "paso $p: hay latido '... sigue trabajando (Ns)'" "printf '%s\n' \"\$OP\" | grep -Eq '^ +\.\.\. sigue trabajando \([0-9]+s\)\$'"
  check "paso $p: el latido sale entre inicio y fin"      "[ \"\$(seq_de \"\$OP\")\" = 'iniciando,salida del paso,sigue trabajando,terminado en,' ]"
done
for p in 1 2 3 4 5 6 9; do
  OQ="$(corre "ejecutar_paso $p" 2.3)"
  check "paso $p: NO hay latido" "! printf '%s\n' \"\$OQ\" | grep -q 'sigue trabajando'"
done

# el latido de un paso no sigue vivo en el siguiente (7 y luego 3: ninguno tras el fin del 7)
OS="$(LENTO=2.3 bash -c "source $T/arnes.sh; ejecutar_paso 7; ejecutar_paso 3" 2>&1)"
tras7() { printf '%s\n' "$OS" | sed -n '/^\[7\/9\] terminado/,$p' | grep -c 'sigue trabajando'; }
check "tras terminar el 7 no hay más latidos en el paso 3" '[ "$(tras7)" = 0 ]'

# --- 4. Sin huérfanos ---
corre 'ejecutar_paso 7' 2.3 >/dev/null; sleep 2
check "terminar el paso 7 mata el latido (sin huérfanos)" "! pgrep -f 'sleep $MARCA' >/dev/null"
# salida abrupta en medio del paso (trap EXIT): el paso hace exit con el latido activo
LENTO=0 bash -c "source $T/arnes.sh; FUNCS[8]='exit 0'; ejecutar_paso 8" >/dev/null 2>&1; sleep 2
check "exit en medio del paso 8 mata el latido (trap EXIT)" "! pgrep -f 'sleep $MARCA' >/dev/null"
# control: sin trap EXIT sí queda huérfano (demuestra que el chequeo detecta huérfanos)
LENTO=0 bash -c "source $T/arnes.sh; trap - EXIT; FUNCS[8]='exit 0'; ejecutar_paso 8" >/dev/null 2>&1; sleep 0.5
check "control: sin trap EXIT el latido SÍ queda vivo" "pgrep -f 'sleep $MARCA' >/dev/null"
sleep 2

# --- 5. Uso en los tres lugares y nada de llamada directa ---
en_all() { awk '/^if \[ "\$RUN_ALL" -eq 1 \]/{a=1} a&&/ejecutar_paso "\$i"/{f=1} END{exit !f}' "$ROOTSH"; }
check "bucle de --all usa ejecutar_paso" en_all
check "menú opción a usa ejecutar_paso"        "grep -Eq '^ +a\) for i in .*ejecutar_paso \"\\\$i\"' '$ROOTSH'"
check "menú opción numérica usa ejecutar_paso" "grep -Eq '^ +\[1-9\]\) ejecutar_paso \"\\\$op\"' '$ROOTSH'"
directas() { grep -c '"${FUNCS\[' "$ROOTSH"; }
dentro() { awk '/^ejecutar_paso\(\)/{a=1} a&&/"\$\{FUNCS\[/{f=1} a&&/^}/{exit} END{exit !f}' "$ROOTSH"; }
check "FUNCS[n] se llama una sola vez y dentro de ejecutar_paso" '[ "$(directas)" -eq 1 ] && dentro'
check "en el código el latido es solo de los pasos 7|8" "awk '/^ejecutar_paso\(\)/{a=1} a&&/^ +7\|8\)/{f=1} a&&/^}/{exit} END{exit !f}' '$ROOTSH'"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
