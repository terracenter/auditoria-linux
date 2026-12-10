#!/usr/bin/env bash
# test-actividad.sh — paso 8 de auditoria-root-acceso.sh: informe de actividad de 30 días.
# Extrae la función real del script y la corre con ausearch/journalctl/last FALSOS y archivos de
# prueba (usuarios sintéticos alice, bob, carol; claves inventadas): sin root, sin red, sin tocar el host.
# Uso: ./tests/test-actividad.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$AQUI/auditoria-root-acceso.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()   { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad()  { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

mkdir -p "$T/bin" "$T/home/alice" "$T/home/bob" "$T/root"
cat >"$T/passwd" <<EOF
root:x:0:0:root:$T/root:/bin/bash
alice:x:1001:1001::$T/home/alice:/bin/bash
bob:x:1002:1002::$T/home/bob:/bin/bash
EOF
# .bash_history: alice con fechas (HISTTIMEFORMAT), bob sin fechas y con una clave inventada
E1="$(date -d '2026-11-24 12:00:00' +%s)"
printf '#%s\nls -la /etc\n#%s\nfoobar --raro\n' "$E1" "$E1" >"$T/home/alice/.bash_history"
printf 'mysql -u root -pInventada123\nrm -rf /tmp/z\n' >"$T/home/bob/.bash_history"
# auditd (ausearch -i): un USER_CMD de alice
cat >"$T/bin/ausearch" <<'EOF'
#!/bin/bash
[ "${FAKE_AUDIT:-1}" = 1 ] || { echo "<no matches>"; exit 1; }
echo "type=USER_CMD msg=audit(11/20/2026 10:15:00.123:501) : pid=11 uid=alice auid=alice ses=1 msg='cwd=/home/alice cmd=apt update terminal=pts/0 res=success'"
EOF
# sudo (journalctl -o short-iso): carol reinicia un servicio
cat >"$T/bin/journalctl" <<'EOF'
#!/bin/bash
echo "2026-11-22T11:00:00-0400 h sudo[1]: carol : TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/usr/bin/systemctl restart nginx"
EOF
# logins (last -F)
cat >"$T/bin/last" <<'EOF'
#!/bin/bash
echo "alice    pts/0        192.0.2.4        Mon Nov 23 08:00:00 2026   still logged in"
echo ""
echo "wtmp begins Mon Nov  1 00:00:00 2026"
EOF
chmod +x "$T"/bin/*

extraer() { { sed -n '/^have()/p;/^say()/p' "$SCRIPT"; sed -n '/^# --- actividad 30 dias/,/^paso_09_empaquetar/p' "$SCRIPT" | sed '$d'; }; }
correr() { # $1 = directorio de evidencia; el resto va por env
  mkdir -p "$1"
  env PATH="$T/bin:$PATH" PASSWD_F="$T/passwd" ROOT_HOME="$T/root" AUTH_LOGS="$T/no-hay.log" \
      ACT_DESDE="2000-01-01 00:00:00" "${@:2}" \
      bash -c "declare -A ESTADO; EVID='$1'; $(extraer)"$'\n'"paso_08_actividad" 2>&1
}

# A. con auditd: se prefiere a sudo; historial con fecha = no verificable
OUT="$(correr "$T/a")"
TSV="$T/a/08-actividad-30-dias.tsv"; MD="$T/a/08-actividad-30-dias.md"
check "A: genera el .md y el .tsv" "[ -s '$MD' ] && [ -s '$TSV' ]"
check "A: encabezado del .tsv" "[ \"\$(head -1 '$TSV')\" = \"\$(printf 'fecha-hora\tusuario\tcomando\tresumen\tfuente\tverificable')\" ]"
fila() { awk -F'\t' -v f="$1" -v u="$2" -v c="$3" -v r="$4" -v s="$5" -v v="$6" '$1==f&&$2==u&&$3==c&&$4==r&&$5==s&&$6==v{x=1} END{exit !x}' "$TSV"; }
check "A: fila de auditd (alice, apt update) verificable" "fila '2026-11-20 10:15:00' alice 'apt update' 'Instala o actualiza paquetes' auditd verificable"
check "A: con auditd no entra el log de sudo (carol)" "! awk -F'\t' '\$2==\"carol\"{x=1} END{exit !x}' '$TSV'"
check "A: login de alice con fecha completa, verificable" "awk -F'\t' '\$1==\"2026-11-23 08:00:00\"&&\$2==\"alice\"&&\$5==\"logins\"&&\$6==\"verificable\"{x=1} END{exit !x}' '$TSV'"
check "A: historial con fecha entra como no verificable" "fila '2026-11-24 12:00:00' alice 'ls -la /etc' 'Lista o lee archivos' bash_history 'no verificable'"
check "A: comando desconocido = Comando no reconocido" "awk -F'\t' '\$3==\"foobar --raro\"&&\$4==\"Comando no reconocido\"{x=1} END{exit !x}' '$TSV'"
check "A: historial sin fecha (bob) NO entra a la tabla" "! awk -F'\t' '\$2==\"bob\"{x=1} END{exit !x}' '$TSV'"
check "A: el .md avisa que el historial de bob no es auditable" "awk '/bob/&&/no auditable/{x=1} END{exit !x}' '$MD'"
check "A: la clave sale en claro arriba del .md" "head -20 '$MD' | awk '/-pInventada123/{x=1} END{exit !x}'"
check "A: el texto de la clave pide verificar y cambiar" "head -20 '$MD' | awk '/Verifique si sigue vigente y cámbiela/{x=1} END{exit !x}'"
check "A: la clave sale en pantalla al terminar" "printf '%s' \"\$OUT\" | awk '/-pInventada123/{x=1} END{exit !x}'"
check "A: filas del .md = filas del .tsv" "[ \"\$(awk '/^\\| [0-9]{4}-/' '$MD' | wc -l)\" = \"\$(tail -n +2 '$TSV' | wc -l)\" ]"
check "A: marca el paso 8 como ok" "printf '%s' \"\$OUT\" | awk '/Paso 8 listo/{x=1} END{exit !x}'"

# B. sin auditd: se usa el log de sudo
correr "$T/b" FAKE_AUDIT=0 >/dev/null
TSV="$T/b/08-actividad-30-dias.tsv"
check "B: sin auditd entra sudo (carol, systemctl)" "awk -F'\t' '\$1==\"2026-11-22 11:00:00\"&&\$2==\"carol\"&&\$3==\"/usr/bin/systemctl restart nginx\"&&\$4==\"Gestiona un servicio\"&&\$5==\"sudo\"&&\$6==\"verificable\"{x=1} END{exit !x}' '$TSV'"
check "B: recomienda instalar auditd" "awk '/auditd/&&/[Rr]ecomend/{x=1} END{exit !x}' '$T/b/08-actividad-30-dias.md'"

# C. sin ninguna fuente: se dice, no se inventa
mkdir -p "$T/vacio"; : >"$T/passwd-vacio"
cat >"$T/bin/last" <<'EOF'
#!/bin/bash
exit 0
EOF
cat >"$T/bin/journalctl" <<'EOF'
#!/bin/bash
exit 0
EOF
correr "$T/c" FAKE_AUDIT=0 PASSWD_F="$T/passwd-vacio" ROOT_HOME="$T/vacio" >/dev/null
check "C: dice que no hay registro" "awk '/no hay registro/{x=1} END{exit !x}' '$T/c/08-actividad-30-dias.md'"
check "C: el .tsv solo trae el encabezado" "[ \"\$(wc -l <'$T/c/08-actividad-30-dias.tsv')\" = 1 ]"

# D. estructura del script: paso 9 = empaquetar, menú 1-9
check "D: existe paso_09_empaquetar" "awk '/^paso_09_empaquetar\\(\\)/{x=1} END{exit !x}' '$SCRIPT'"
check "D: el menú acepta 1-9" "awk '/\\[1-9\\]\\) /{x=1} END{exit !x}' '$SCRIPT'"
check "D: empaquetar exige los pasos 1 a 8" "awk '/for i in 1 2 3 4 5 6 7 8; do \\[/{x=1} END{exit !x}' '$SCRIPT'"

# E. corrida completa (como test-aviso): el paso 8 deja su evidencia y no falta ningún paso
# root simulado con unshare -Ur ($EUID=0 real; el script ya no acepta un shim de id)
if unshare -Ur true 2>/dev/null; then
  env -u SUDO_USER setsid -w unshare -Ur bash "$SCRIPT" -y --all -o "$T/e" </dev/null >/dev/null 2>&1
fi
EV="$(ls -d "$T"/e/auditoria-root-*/ 2>/dev/null | head -1)"
check "E: la corrida completa deja 08-actividad-30-dias.md" "[ -s '${EV}08-actividad-30-dias.md' ]"
check "E: MANIFEST sin pasos pendientes" "awk '/^pasos_sin_ejecutar=ninguno\$/{x=1} END{exit !x}' '${EV}MANIFEST.txt'"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
