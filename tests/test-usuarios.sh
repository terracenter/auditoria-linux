#!/usr/bin/env bash
# test-usuarios.sh — pruebas del reporte de usuarios con acceso (hechos, sin lista) del paso 2 de
# auditoria-root-acceso.sh. Extrae las funciones del script y las corre con getent/last/journalctl/
# sshd/passwd/ssh-keygen FALSOS al inicio del PATH y archivos de prueba: sin root, sin red, sin tocar el host.
# Uso: ./tests/test-usuarios.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$AQUI/auditoria-root-acceso.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()   { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad()  { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

mkdir -p "$T/bin" "$T/etc/sudoers.d" "$T/root/.ssh"
cat >"$T/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/bash
daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin
alice:x:1001:1001::/home/alice:/bin/bash
bob:x:1002:1002::/home/bob:/bin/bash
carol:x:1003:1003::/home/user:/bin/bash
svcapp:x:1004:1004::/srv/app:/usr/sbin/nologin
toor:x:0:0:alt root:/root:/bin/sh
nobody:x:65534:65534::/nonexistent:/usr/sbin/nologin
EOF
printf 'root ALL=(ALL:ALL) ALL\n%%sudo ALL=(ALL:ALL) ALL\n' >"$T/etc/sudoers"
printf '# comentario\nDefaults env_reset\n%%infra ALL=(ALL) ALL\nADMINS ALL=(ALL) ALL\nfrank ALL=(ALL) NOPASSWD: ALL\n' >"$T/etc/sudoers.d/10-x"
printf 'Oct 16 12:00:00 h sudo:   dave : TTY=pts/1 ; PWD=/ ; USER=root ; COMMAND=/bin/ls\n' >"$T/auth.log"
printf '#!/bin/bash\ncase "$1 $2" in\n "group sudo") echo "sudo:x:27:alice,bob";;\n "group wheel") echo "wheel:x:10:root";;\n "group infra") echo "infra:x:900:erin,ivan";;\n *) exit 2;;\nesac\n' >"$T/bin/getent"
printf '#!/bin/bash\nprintf "alice pts/0 192.0.2.4 Mon Oct 1 10:00 still logged in\\ngrace pts/1 192.0.2.5 Mon Oct 1 09:00 - 09:30\\nalice2 pts/2 x Mon\\nroot pts/0 192.0.2.9 Mon Oct 1\\nreboot system boot 6.1 Mon Oct 1\\n\\nwtmp begins Mon Oct 1\\n"\n' >"$T/bin/last"
printf '#!/bin/bash\necho "Oct 16 12:00:00 h sudo[1]: carol : TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/bin/vim x"\necho "Oct 16 12:00:01 h sudo[2]: pam_unix(sudo:session): session opened for user root(uid=0) by carol(uid=1000)"\necho "Oct 16 12:00:02 h sudo[3]: heidi : TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/bin/id"\n' >"$T/bin/journalctl"
printf '#!/bin/bash\n[ "${FAKE_SSHD_FAIL:-0}" = 1 ] && exit 1\necho "permitrootlogin ${FAKE_PRL:-no}"\n' >"$T/bin/sshd"
printf '#!/bin/bash\necho "root ${FAKE_PW:-L} 2024-10-11 0 99999 7 -1"\n' >"$T/bin/passwd"
printf '#!/bin/bash\necho "256 SHA256:HUELLA root@host-ejemplo (ED25519)"\n' >"$T/bin/ssh-keygen"
chmod +x "$T"/bin/*

# funciones reales del script (no copias): bloque de política + have()
extraer() { { sed -n '/^have()/p' "$SCRIPT"; sed -n '/^# --- usuarios con acceso/,/^# --- paso 2/p' "$SCRIPT" | sed '$d'; }; }
correr() { # $1 = código a ejecutar con las funciones cargadas; el resto de variables va por env
  env PATH="$T/bin:$PATH" PASSWD_F="$T/etc/passwd" SUDOERS_F="$T/etc/sudoers" SUDOERS_D="$T/etc/sudoers.d" \
      ROOT_HOME="$T/root" AUTH_LOGS="$T/auth.log" "${@:2}" \
      bash -c "$(extraer)"$'\n'"$1" 2>&1
}

# A. candidatos y clasificación (root cerrado)
: >"$T/ev.txt"
OUT="$(correr "usuarios_con_acceso '$T/ev.txt' '$T/ban.txt'")"
u() { printf '%s\n' "$OUT" | grep -q "^USUARIO $1 \[origen: $2"; }
check "alice (cuenta local): sale como hecho con su origen" "u alice cuenta-local"
check "carol (cuenta local): sale como hecho, sin juicio" "u carol cuenta-local"
check "dave (solo en auth.log): sale con origen sudo-log" "u dave sudo-log"
check "bob (en grupo sudo): sale con origen grupo-sudo" "u bob '.*grupo-sudo'"
check "ivan (miembro de %infra en sudoers): origen sudoers-%infra" "u ivan '.*sudoers-%infra'"
check "erin (en %infra): sale como hecho" "u erin '.*sudoers-%infra'"
check "frank (usuario directo en sudoers): origen sudoers" "u frank '.*sudoers'"
check "grace (solo en wtmp): origen login-wtmp" "u grace login-wtmp"
check "heidi (solo en el journal de sudo): origen sudo-log" "u heidi sudo-log"
check "alice2 NO se confunde con alice (nombre exacto)" "u alice2 '.*'"
check "toor (UID 0 que no es root): origen UID0-no-root" "u toor UID0-no-root"
check "alias de sudoers: REVISAR A MANO" "printf '%s\n' \"\$OUT\" | grep -q '^REVISAR A MANO: ADMINS '"
check "cuenta de servicio nologin y nobody no aparecen" "! printf '%s\n' \"\$OUT\" | grep -qE 'svcapp|nobody|daemon'"
check "root, reboot y wtmp nunca salen como usuarios" "! printf '%s\n' \"\$OUT\" | grep -qE '^USUARIO (reboot|wtmp|root|shutdown) '"
check "sin lista: no hay AUTORIZADO ni bandera por usuario" "! printf '%s\n' \"\$OUT\" | grep -qE 'AUTORIZADO|no está en la lista|BANDERA ROJA: (alice|bob|carol|dave|erin|ivan|frank|grace|heidi|toor)'"
check "contador: 0 banderas con root cerrado (los usuarios no son bandera)" "printf '%s\n' \"\$OUT\" | grep -qx 'BANDERAS_ROJAS=0'"
check "root cerrado: ninguna bandera de root" "! printf '%s\n' \"\$OUT\" | grep -q '^BANDERA ROJA: root '"
check "archivo de banderas vacío con root cerrado" "[ ! -s '$T/ban.txt' ]"
check "evidencia cruda guarda la lista de candidatos" "grep -q '^bob|' '$T/ev.txt'"
check "avisa que IPA se revisa en el servidor" "printf '%s\n' \"\$OUT\" | grep -q '^MANUAL(FreeIPA)'"

# B. root activo
printf 'ssh-ed25519 AAAA root@host-ejemplo\n# comentario\n' >"$T/root/.ssh/authorized_keys"
OUT="$(correr "usuarios_con_acceso '$T/ev.txt' '$T/ban.txt'")"
check "root con llave: BANDERA ROJA con huella y comentario" "printf '%s\n' \"\$OUT\" | grep -q '^BANDERA ROJA: root 1 llave(s) SSH autorizadas para root .*SHA256:HUELLA root@host-ejemplo'"
check "root con llave y todo lo demás cerrado: solo 1 bandera de root" "[ \"\$(printf '%s\n' \"\$OUT\" | grep -c '^BANDERA ROJA: root ')\" = 1 ]"
check "root con llave: contador 1" "printf '%s\n' \"\$OUT\" | grep -qx 'BANDERAS_ROJAS=1'"
: >"$T/root/.ssh/authorized_keys"; printf '# solo comentario\n' >>"$T/root/.ssh/authorized_keys"
check "authorized_keys solo con comentarios: root no activo" "[ -z \"\$(correr root_activo)\" ]"
rm -f "$T/root/.ssh/authorized_keys"
check "root totalmente cerrado: root_activo no imprime nada" "[ -z \"\$(correr root_activo)\" ]"
check "PermitRootLogin yes: BANDERA" "correr root_activo FAKE_PRL=yes | grep -q 'valores: yes'"
check "PermitRootLogin prohibit-password también es acceso de root" "correr root_activo FAKE_PRL=prohibit-password | grep -q 'valores: prohibit-password'"
check "sshd -T ilegible (sin root): no se da por bueno, sale desconocido" "correr root_activo FAKE_SSHD_FAIL=1 | grep -q 'valores: desconocido'"
check "contraseña de root sin bloquear (P): BANDERA" "correr root_activo FAKE_PW=P | grep -q 'no está bloqueada (passwd -S: P)'"
check "root sin contraseña (NP): BANDERA" "correr root_activo FAKE_PW=NP | grep -q 'passwd -S: NP'"
check "contraseña bloqueada estilo RHEL (LK): sin bandera" "[ -z \"\$(correr root_activo FAKE_PW=LK)\" ]"

# C. el script no trae listas de usuarios autorizados ni de una organización
check "sin listas de usuarios autorizados en el script" "! grep -qE 'USUARIOS_(PAM|IPA)_AUTORIZADOS|usuario_autorizado' '$SCRIPT'"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
