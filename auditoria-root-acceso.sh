#!/usr/bin/env bash
# auditoria-root-acceso.sh — menú de auditoría de seguridad básica (SOLO LECTURA)
# Prioridad: determinar quién habilitó el acceso root por SSH.
# Uso: sudo ./auditoria-root-acceso.sh [--all] [-y] [-o DIR] [--version]
#   -y  da por aceptado el aviso de responsabilidad (se muestra igual)
#   --version  muestra la versión y termina
# No instala paquetes, no modifica configuración, no toca la red. Excepciones declaradas:
#  - Lynis escribe /var/run/lynis.pid y temporales en /tmp (se borran al terminar).
#  - `sudo -l -U root` (solo con FreeIPA/sssd) deja una entrada en el log de sudo.
# Nota: el [rc=N] de la evidencia es el del último comando de un pipe, no de todo el pipe.
set -u
set -o pipefail
# PATH fijo a directorios del sistema: un comando falso en el PATH del llamador no entra a la evidencia (H4).
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

VERSION="0.15.0"
OUT_BASE="$PWD"   # la evidencia queda en el directorio actual (sin /tmp)
RUN_ALL=0
ASSUME_YES=0

AVISO_RESPONSABILIDAD='Aviso de responsabilidad. Esta auditoría lee la configuración del host y puede encontrar información delicada: claves en comandos, usuarios, llaves y registros de actividad. Quien ejecuta la auditoría es el único responsable de esa información: de dónde la guarda, a quién se la entrega y qué hace con ella. Ejecútela solo con autorización del dueño del host.'

while [ $# -gt 0 ]; do
  case "$1" in
    --all) RUN_ALL=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    -o) shift; OUT_BASE="${1:?falta DIR}" ;;
    -V|--version) printf 'auditoria-root-acceso.sh %s\n' "$VERSION"; exit 0 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "Opción desconocida: $1" >&2; exit 2 ;;
  esac
  shift
done

printf 'auditoria-root-acceso.sh versión %s\n' "$VERSION"

# Aviso de responsabilidad: con -y se muestra y se da por aceptado; sin -y pide escribir si.
printf '\n%s\n\n' "$AVISO_RESPONSABILIDAD"
if [ "$ASSUME_YES" -ne 1 ]; then
  if [ -t 0 ]; then
    read -r -p "Escriba si para aceptar y continuar: " _ok || _ok=""
    case "$_ok" in si|SI|Si|sí|Sí) ;; *) echo "No aceptado: la auditoría no se ejecuta." >&2; exit 1 ;; esac
  else
    echo "Sin terminal no puedo pedir la aceptación: use -y si acepta el aviso." >&2; exit 1
  fi
fi

if [ "$EUID" -ne 0 ]; then
  echo "Ejecuta con sudo/root: sin privilegios la evidencia queda incompleta." >&2
  exit 1
fi

# Registro opcional para el MANIFEST (H6, D4): operador, autorización y ticket son PREGUNTAS del script, no
# opciones de línea de comandos. Con -y o sin terminal no pregunta y registra "no registrada". Con terminal
# muestra un resumen, pide confirmar y permite corregir; lo vacío queda "no registrada".
OPERADOR=""; AUTORIZACION=""; TICKET=""
pedir_registro() {
  local NR='no registrada' o a t r
  if [ "$ASSUME_YES" -eq 1 ] || [ ! -t 0 ]; then
    OPERADOR="$NR"; AUTORIZACION="$NR"; TICKET="$NR"; return 0
  fi
  printf '%s\n' "Registro de la auditoría (opcional: Enter deja «$NR»)."
  while true; do
    read -r -p "Operador (quién ejecuta la auditoría): " o || o=""
    read -r -p "Autorizado por (quién autorizó la auditoría): " a || a=""
    read -r -p "Ticket (número de solicitud): " t || t=""
    # una sola línea, sin caracteres de control ni espacios en los bordes (no se puede inyectar líneas al MANIFEST)
    o="$(printf '%s' "$o" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    a="$(printf '%s' "$a" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    t="$(printf '%s' "$t" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    OPERADOR="${o:-$NR}"; AUTORIZACION="${a:-$NR}"; TICKET="${t:-$NR}"
    printf '\n%s\n' "Resumen para revisar:"
    printf '  Operador:     %s\n  Autorizado por: %s\n  Ticket:       %s\n' "$OPERADOR" "$AUTORIZACION" "$TICKET"
    read -r -p "¿Confirma estos datos? (si = continuar, no = corregir): " r || r="si"
    case "$r" in si|SI|Si|sí|Sí) break ;; esac
  done
}
pedir_registro

HOST="$(hostname -s 2>/dev/null || echo desconocido)"
TS="$(date -u +%Y%m%dT%H%M%SZ)"   # UTC con zona explícita (H6)
EVID="$OUT_BASE/auditoria-root-${HOST}-${TS}"
umask 077   # evidencia y paquete solo legibles por root desde su creación
[ -L "$OUT_BASE" ] && { echo "$OUT_BASE es un symlink: abortando" >&2; exit 1; }
mkdir -p "$OUT_BASE" && mkdir "$EVID" || { echo "No puedo crear $EVID" >&2; exit 1; }
printf '%s\n' "$AVISO_RESPONSABILIDAD" >"$EVID/00-AVISO.txt"   # primera página del informe

# --- utilidades -------------------------------------------------------------
declare -A ESTADO   # paso -> pendiente|ok|parcial
# run: ejecuta un comando y guarda "$ cmd", salida y rc en el archivo de evidencia.
run() {
  local f="$1"; shift
  { printf '$ %s\n' "$*"; "$@" 2>&1; printf '[rc=%s]\n\n' "$?"; } >>"$f" 2>&1
}
have() { command -v "$1" >/dev/null 2>&1; }
say()  { printf '%s\n' "$*"; }
# Si se ejecutó con sudo, lo generado pasa a ser del usuario que invocó (no de root).
devolver_dueno() {
  [ "$EUID" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] || return 0
  local g; g="$(id -gn "$SUDO_USER" 2>/dev/null || echo "$SUDO_USER")"
  [ -d "$EVID" ] && chown -R "$SUDO_USER:$g" "$EVID" 2>/dev/null
  local f; for f in "$OUT_BASE/auditoria-root-${HOST}-${TS}.tar.gz" "$OUT_BASE/auditoria-root-${HOST}-${TS}.tar.gz.sha256"; do
    [ -e "$f" ] && chown "$SUDO_USER:$g" "$f" 2>/dev/null
  done
  return 0
}

# detectar_agente: estado de un agente por evidencia (paquete, binario, unidad systemd, config).
# Uso: detectar_agente ARCHIVO ETIQUETA "unidades" "binarios" "configs" "directivas" "paquetes"
# Imprime en stdout: activo | instalado-inactivo | no. La evidencia va a ARCHIVO.
# De la config solo copia las directivas listadas: nunca claves PSK, usuarios, contraseñas ni proxy.
detectar_agente() {
  local f="$1" etiqueta="$2" unidades="$3" binarios="$4" configs="$5" directivas="$6" paquetes="$7"
  local u b c p inst="no" act="no"
  printf '## agente %s
' "$etiqueta" >>"$f"
  for p in $paquetes; do
    if have dpkg-query && dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed'; then
      inst="si"; run "$f" dpkg-query -W "$p"
    elif have rpm && rpm -q "$p" >/dev/null 2>&1; then
      inst="si"; run "$f" rpm -q "$p"
    fi
  done
  for b in $binarios; do
    have "$b" && { inst="si"; run "$f" bash -c "command -v $b; $b --version 2>&1 | head -1"; }
  done
  if have systemctl; then
    for u in $unidades; do
      if systemctl list-unit-files --no-legend "$u.service" 2>/dev/null | grep -q .; then
        inst="si"
        run "$f" systemctl is-enabled "$u"
        run "$f" systemctl is-active "$u"
        [ "$(systemctl is-active "$u" 2>/dev/null)" = active ] && act="si"
      fi
    done
  fi
  for c in $configs; do   # sin comillas: admite globs como conf.d/*.cfg
    [ -f "$c" ] && run "$f" bash -c "echo '# $c'; grep -hE '^[[:space:]]*($directivas)[[:space:]]*=' '$c' | sed -E 's#(//)[^/@[:space:]]*@#\1***@#'"
  done
  if [ "$act" = si ]; then echo activo
  elif [ "$inst" = si ]; then echo instalado-inactivo
  else echo no; fi
}

# --- paso 1: preflight ------------------------------------------------------
paso_01_preflight() {
  local f="$EVID/01-preflight.txt"; : >"$f"
  run "$f" date -u +%FT%TZ
  run "$f" hostname -f
  run "$f" uname -a
  run "$f" cat /etc/os-release
  run "$f" id
  run "$f" uptime
  run "$f" bash -c "ip -br addr 2>/dev/null || ip addr"
  have systemctl && run "$f" systemctl is-system-running

  # FreeIPA: se decide por evidencia, no por suposición.
  local ipa="no"
  [ -f /etc/ipa/default.conf ] && ipa="si"   # enrolado (el paquete solo no basta)
  [ -f /etc/sssd/sssd.conf ] && run "$f" bash -c 'grep -E "^(\[|id_provider|auth_provider|access_provider|sudo_provider|ipa_domain|ldap_uri)" /etc/sssd/sssd.conf 2>&1'
  have sssctl && run "$f" sssctl domain-list
  [ -f /etc/ipa/default.conf ] && run "$f" cat /etc/ipa/default.conf
  run "$f" systemctl is-active sssd
  printf 'FREEIPA=%s\n' "$ipa" | tee -a "$f" >"$EVID/.freeipa"

  # Agentes de monitoreo e inventario (Zabbix, GLPI): se reportan como hechos, sin juzgar.
  local zbx glpi
  zbx="$(detectar_agente "$f" zabbix "zabbix-agent2 zabbix-agent" "zabbix_agent2 zabbix_agentd" \
    "/etc/zabbix/zabbix_agent2.conf /etc/zabbix/zabbix_agentd.conf" \
    "Server|ServerActive|Hostname|TLSConnect|TLSAccept" "zabbix-agent2 zabbix-agent")"
  glpi="$(detectar_agente "$f" glpi "glpi-agent" "glpi-agent" \
    "/etc/glpi-agent/agent.cfg /etc/glpi-agent/conf.d/*.cfg" \
    "server|tag|local|no-ssl-check" "glpi-agent")"
  printf 'ZABBIX_AGENT=%s\n' "$zbx" | tee -a "$f" >"$EVID/.zabbix"
  printf 'GLPI_AGENT=%s\n' "$glpi" | tee -a "$f" >"$EVID/.glpi"

  # Detección de servicios en escucha (base para firewall/fail2ban).
  run "$f" ss -tulnp
  # Herramientas disponibles (informativo; no se instala nada).
  local t
  for t in sshd nft iptables ufw firewall-cmd fail2ban-client auditctl ausearch journalctl lynis; do
    have "$t" && printf 'tool:%s=si\n' "$t" >>"$f" || printf 'tool:%s=no\n' "$t" >>"$f"
  done
  ESTADO[1]="ok"
  say "Paso 1 listo → $f  (FreeIPA: $ipa | Zabbix agent: $zbx | GLPI agent: $glpi)"
}

pendiente() { say "Paso $1 ($2): aún no implementado en este esqueleto."; ESTADO[$1]="pendiente"; }

# --- usuarios con acceso (solo lectura: se reportan como hechos, sin juzgar contra listas) -----
# Se informa quién tiene cuenta, poder o rastro de acceso y por qué origen. Decidir si es correcto
# le corresponde a quien lee el informe. Root activo sí se reporta como hallazgo.
# Como root (uid 0) las rutas son fijas: el entorno no puede redirigir la lectura (H4, evidencia
# falsificable). Solo sin privilegios se aceptan por entorno (pruebas con HOME falso).
if [ "$EUID" -eq 0 ]; then
  PASSWD_F="/etc/passwd"
  SUDOERS_F="/etc/sudoers"
  SUDOERS_D="/etc/sudoers.d"
  ROOT_HOME="/root"
  AUTH_LOGS="/var/log/auth.log* /var/log/secure*"
else
  PASSWD_F="${PASSWD_F:-/etc/passwd}"
  SUDOERS_F="${SUDOERS_F:-/etc/sudoers}"
  SUDOERS_D="${SUDOERS_D:-/etc/sudoers.d}"
  ROOT_HOME="${ROOT_HOME:-/root}"
  AUTH_LOGS="${AUTH_LOGS:-/var/log/auth.log* /var/log/secure*}"
fi

# usuarios_candidatos: usuarios con cuenta, poder o rastro de acceso en el host. Imprime usuario|origen.
usuarios_candidatos() {
  local g t
  awk -F: '$3>=1000 && $3!=65534 && $7!~/(nologin|false)$/ {print $1"|cuenta-local"} $3==0 && $1!="root" {print $1"|UID0-no-root"}' "$PASSWD_F" 2>/dev/null
  for g in sudo wheel admin; do
    getent group "$g" 2>/dev/null | awk -F: -v g="$g" '$4!="" {n=split($4,a,","); for(i=1;i<=n;i++) print a[i]"|grupo-"g}'
  done
  cat "$SUDOERS_F" "$SUDOERS_D"/* 2>/dev/null | grep -vE '^[[:space:]]*(#|$)' \
    | grep -vE '^[[:space:]]*(Defaults|Cmnd_Alias|User_Alias|Host_Alias|Runas_Alias)' | awk '{print $1}' | tr ',' '\n' | sort -u \
    | while read -r t; do
        case "$t" in
          root|"") ;;
          %*) g="${t#%}"; getent group "$g" 2>/dev/null | awk -F: -v g="$g" '{n=split($4,a,","); for(i=1;i<=n;i++) if(a[i]!="") print a[i]"|sudoers-%"g}' ;;
          [A-Z_][A-Z0-9_]*) printf '%s|ALIAS-sudoers\n' "$t" ;;
          *) printf '%s|sudoers\n' "$t" ;;
        esac
      done
  last -w 2>/dev/null | awk 'NF && $1!~/^(reboot|shutdown|runlevel|wtmp|root)$/ && $1!~/^\(/ {print $1"|login-wtmp"}'
  { have journalctl && journalctl --no-pager -q _COMM=sudo 2>/dev/null
    # shellcheck disable=SC2086
    zcat -f $AUTH_LOGS 2>/dev/null; } | sed -nE 's/.*sudo(\[[0-9]+\])?: +([A-Za-z0-9._-]+) : .*/\2|sudo-log/p'
}

# usuarios_unificar: stdin usuario|origen (repetidos) → una línea por usuario, orígenes unidos con +. Descarta root.
usuarios_unificar() {
  grep -E '^[A-Za-z0-9._-]+\|' | grep -v '^root|' \
    | awk -F'|' '{ if(!($1 in o)) o[$1]=$2; else if(index("+" o[$1] "+", "+" $2 "+")==0) o[$1]=o[$1] "+" $2 } END{for(u in o) print u "|" o[u]}' | sort
}

# root_activo: un motivo por línea; vacío = root no está activo (SSH bloqueado, contraseña bloqueada, sin llaves).
root_activo() {
  local a r st k n vals="" fp
  if have sshd; then
    for a in 127.0.0.1 10.0.0.1 192.168.1.1 203.0.113.1; do
      r="$(sshd -T -C "user=root,host=remoto,addr=$a" 2>/dev/null | awk '$1=="permitrootlogin"{print $2}')"
      [ -n "$r" ] || r="desconocido"
      [ "$r" = no ] || case " $vals " in *" $r "*) ;; *) vals="$vals $r" ;; esac
    done
    [ -z "$vals" ] || echo "PermitRootLogin efectivo de root no es 'no' o no se pudo leer (valores:${vals})"
  fi
  st="$(passwd -S root 2>/dev/null | awk '{print $2}')"
  case "$st" in
    L|LK) ;;
    "") echo "no se pudo leer el estado de la contraseña de root" ;;
    *) echo "la contraseña de root no está bloqueada (passwd -S: $st)" ;;
  esac
  for k in "$ROOT_HOME/.ssh/authorized_keys" "$ROOT_HOME/.ssh/authorized_keys2"; do
    [ -f "$k" ] || continue
    n="$(grep -cvE '^[[:space:]]*(#|$)' "$k")"
    [ "$n" -gt 0 ] || continue
    fp="$(ssh-keygen -lf "$k" 2>/dev/null | awk '{printf "%s%s %s", (NR>1?"; ":""), $2, $3}')"
    echo "$n llave(s) SSH autorizadas para root en $k [${fp:-sin huellas}]"
  done
}

# usuarios_con_acceso: reporta los usuarios del host como hechos. $1 = evidencia cruda, $2 = archivo de banderas.
# Imprime el resumen; deja en $2 una línea usuario|motivo por cada hallazgo de root activo.
usuarios_con_acceso() {
  local f="$1" b="$2" u o m n=0 cand
  : >"$b"
  cand="$(usuarios_candidatos | usuarios_unificar)"
  { printf '## usuarios con cuenta, poder o rastro de acceso (usuario|origen)\n%s\n\n' "$cand"; } >>"$f"
  printf '\n== USUARIOS CON ACCESO (hechos del host; usted decide si son correctos) ==\n'
  while IFS='|' read -r u o; do
    [ -n "$u" ] || continue
    case "$o" in
      *ALIAS-sudoers*) printf 'REVISAR A MANO: %s es un alias de sudoers; ver quién lo compone en 02-root-acceso.txt\n' "$u" ;;
      *) printf 'USUARIO %s [origen: %s]\n' "$u" "$o" ;;
    esac
  done <<<"$cand"
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    printf 'BANDERA ROJA: root %s\n' "$m"; printf 'root|%s\n' "$m" >>"$b"; n=$((n+1))
  done < <(root_activo)
  printf 'BANDERAS_ROJAS=%s\n' "$n"
  printf 'MANUAL(FreeIPA): las reglas sudo/HBAC del dominio no se ven desde el host; revisar en el servidor IPA quién llega a root.\n'
}

# --- paso 2: acceso a root (quién lo habilitó) --------------------------------
# Solo lectura. Reúne: estado efectivo, línea de tiempo de archivos, y rastros
# de quién los tocó (logs, auditd, historiales). Sin auditd/logs viejos el
# "quién" puede quedar INDETERMINADO: el resumen lo dice explícitamente.
paso_02_root() {
  local f="$EVID/02-root-acceso.txt" r="$EVID/02-resumen.txt"; : >"$f"; : >"$r"
  local u

  # 2.1 Estado efectivo de SSH para root (considera Match y drop-ins).
  if have sshd; then
    run "$f" bash -c 'sshd -T 2>&1 | grep -Ei "^(permitrootlogin|passwordauthentication|pubkeyauthentication|allowusers|allowgroups|denyusers|denygroups|authorizedkeysfile|authorizedkeyscommand|authorizedkeyscommanduser|authorizedprincipalsfile|authorizedprincipalscommand|trustedusercakeys|authenticationmethods|permitemptypasswords|usepam)"'
    run "$f" sshd -T -C user=root,host=localhost,addr=127.0.0.1
    for a in 127.0.0.1 10.0.0.1 192.168.1.1 203.0.113.1; do
      run "$f" bash -c "echo addr=$a; sshd -T -C user=root,host=remoto,addr=$a 2>&1 | grep -iE '^(permitrootlogin|passwordauthentication|authenticationmethods)'"
    done
    run "$f" bash -c 'echo "Bloques Match (pueden cambiar el valor por origen/usuario):"; grep -RniE "^[[:space:]]*Match" /etc/ssh/sshd_config /etc/ssh/sshd_config.d 2>&1'
  else
    say "  sshd no está instalado: se omite el estado efectivo."
  fi
  run "$f" bash -c 'grep -RnEi "^[[:space:]]*(PermitRootLogin|Match|Include|AllowUsers|AllowGroups|DenyUsers|DenyGroups|AuthorizedKeysFile)" /etc/ssh/sshd_config /etc/ssh/sshd_config.d 2>&1'
  # Instalación/paquete: ¿la config difiere de la que trae el paquete?
  have dpkg && run "$f" bash -c 'dpkg -V openssh-server 2>&1'
  have rpm  && run "$f" bash -c 'rpm -V openssh-server 2>&1'

  # 2.2 Línea de tiempo: cuándo cambió cada archivo relevante (ctime = cambio real).
  run "$f" bash -c 'ls -la --time-style=full-iso /etc/ssh /etc/ssh/sshd_config.d 2>&1'
  run "$f" bash -c 'stat -c "%z | mtime=%y | %U:%G %a | %n" /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* /etc/passwd /etc/shadow /etc/group /etc/sudoers /etc/sudoers.d/* /etc/pam.d/su /etc/pam.d/sshd /root/.ssh/authorized_keys /root/.ssh/authorized_keys2 /etc/ssh/authorized_keys/* 2>/dev/null | sort'
  run "$f" bash -c 'find /etc/ssh /root/.ssh /etc/sudoers.d -type f \( -name "*.bak*" -o -name "*.orig" -o -name "*~" -o -name "*.save" -o -name "*.rpmsave" -o -name "*.dpkg-*" \) -exec stat -c "%z | %n" {} + 2>&1'

  # 2.3 Cuentas con poder de root.
  run "$f" bash -c 'awk -F: "\$3==0 {print}" /etc/passwd'
  run "$f" bash -c 'getent passwd root; passwd -S root 2>&1; chage -l root 2>&1'
  run "$f" bash -c 'getent group sudo wheel admin root'
  run "$f" bash -c 'grep -RvE "^[[:space:]]*(#|$)" /etc/sudoers /etc/sudoers.d 2>&1'
  run "$f" bash -c 'grep -vE "^[[:space:]]*(#|$)" /etc/pam.d/su /etc/pam.d/su-l 2>&1'
  run "$f" bash -c 'grep -E "^(passwd|group|shadow|sudoers)" /etc/nsswitch.conf'

  # 2.4 authorized_keys de root: huella y comentario (la llave pública no es secreta).
  local ak
  local akf; akf="$(sshd -T 2>/dev/null | awk '$1=="authorizedkeysfile"{for(i=2;i<=NF;i++)print $i}' | sed "s|%h|/root|g;s|%u|root|g")"
  for ak in /root/.ssh/authorized_keys /root/.ssh/authorized_keys2 $(printf "%s\n" "$akf" | grep "^/"); do
    [ -f "$ak" ] || continue
    run "$f" bash -c "stat -c '%n | ctime=%z | mtime=%y | %U %a' '$ak'; wc -l '$ak'; ssh-keygen -lf '$ak' 2>&1; grep -nE '^(command=|from=|no-)' '$ak' | cut -c1-120"
  done
  run "$f" bash -c 'ls -la /root/.ssh 2>&1'

  # 2.5 Quién entró como root y cuándo.
  run "$f" bash -c 'last -F -n 50 root 2>&1'
  run "$f" bash -c 'lastlog -u root 2>&1'
  run "$f" bash -c 'zgrep -hE "Accepted .* for root from" /var/log/auth.log* /var/log/secure* 2>/dev/null | tail -n 100'
  have journalctl && run "$f" bash -c 'journalctl --no-pager -q -u ssh -u sshd 2>&1 | grep -E "Accepted .* for root from|Failed .* for root from" | tail -n 100'
  have journalctl && run "$f" bash -c 'journalctl --no-pager -q --disk-usage 2>&1; journalctl --no-pager -q 2>&1 | head -n 2'

  # 2.6 Quién modificó (rastros). Cada fuente se guarda aparte para citarla.
  local pat='sshd_config|PermitRootLogin|authorized_keys|passwd root|chpasswd|usermod|visudo|sudoers|sudo -i|sudo su|su -'
  run "$f" bash -c "zgrep -hE 'COMMAND=.*($pat)' /var/log/auth.log* /var/log/secure* 2>/dev/null | tail -n 200"
  have journalctl && run "$f" bash -c "journalctl --no-pager -q _COMM=sudo 2>&1 | grep -E '$pat' | tail -n 200"
  # Historiales de shell (evidencia débil: editable por el dueño).
  run "$f" bash -c "for h in /root/.bash_history /home/*/.bash_history /root/.zsh_history /home/*/.zsh_history; do [ -f \"\$h\" ] && { echo \"== \$h\"; grep -noE '$pat' \"\$h\" | tail -n 50; }; done 2>&1"
  # auditd: la única fuente que atribuye por UID real (auid).
  if have ausearch; then
    run "$f" bash -c 'auditctl -l 2>&1'
    for u in /etc/ssh/sshd_config /etc/ssh/sshd_config.d /root/.ssh/authorized_keys /etc/passwd /etc/shadow /etc/sudoers; do
      run "$f" bash -c "ausearch -i -f '$u' 2>&1 | tail -n 60"
    done
  else
    printf 'AUDITD=no: sin auditd no hay atribución fiable por auid.\n' >>"$f"
  fi

  # 2.7 FreeIPA: root/sudo pueden venir del dominio, no del host.
  if [ -f /etc/ipa/default.conf ] || grep -qs 'id_provider *= *ipa' /etc/sssd/sssd.conf; then
    run "$f" bash -c 'grep -vE "^[[:space:]]*(#|$)" /etc/sssd/sssd.conf 2>&1 | grep -viE "password|secret|authtok"'
    run "$f" bash -c 'sudo -l -U root 2>&1 | head -n 40'
    printf 'MANUAL(FreeIPA): en el servidor IPA con ticket admin: ipa hbacrule-find; ipa sudorule-find; ipa user-show root --all\n' >>"$f"
  fi

  # Resumen mecánico (hechos, sin interpretar).
  {
    printf '== Resumen paso 2 (%s) ==\n' "$HOST"
    printf 'permitrootlogin efectivo (root@localhost): '
    sshd -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | grep -i '^permitrootlogin' || echo 'no determinado'
    printf 'UID 0: '; awk -F: '$3==0{printf "%s ",$1}' /etc/passwd; echo
    local aud=no
    if have auditctl && auditctl -l 2>/dev/null | grep -qE 'sshd_config|authorized_keys|/etc/passwd|/etc/sudoers'; then aud="si, con reglas sobre archivos relevantes"
    elif have auditctl; then aud="instalado SIN reglas sobre sshd_config/authorized_keys/sudoers (no habrá atribución por auid)"; fi
    printf 'auditd: %s\n' "$aud"
    printf 'Match: %s bloque(s) en sshd_config*; el valor efectivo depende de usuario/origen (ver 02-root-acceso.txt, addr=...)\n' "$(grep -RiEc '^[[:space:]]*Match' /etc/ssh/sshd_config /etc/ssh/sshd_config.d 2>/dev/null | awk -F: '{s+=$NF}END{print s+0}')"
    printf 'Vías alternativas de llave: authorizedkeyscommand=%s trustedusercakeys=%s\n' "$(sshd -T 2>/dev/null | awk '$1=="authorizedkeyscommand"{print $2}')" "$(sshd -T 2>/dev/null | awk '$1=="trustedusercakeys"{print $2}')"
    printf 'Archivos clave por ctime (más reciente al final):\n'
    stat -c '  %z  %n' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/* /root/.ssh/authorized_keys /etc/sudoers /etc/sudoers.d/* 2>/dev/null | sort
    printf 'Detalle completo en: %s\n' "$f"
    printf '\n== QUIÉN habilitó root ==\n'
    case "$aud" in
      si*) printf 'Hay auditd con reglas: buscar en 02-root-acceso.txt las líneas ausearch (auid = usuario real). Atribución posible, no automática.\n' ;;
      *) printf 'INDETERMINADO por fuentes del host: sin auditd con reglas no hay atribución fiable. Pistas débiles: ctime de archivos (CUÁNDO, no QUIÉN), sudo en auth.log/journal (solo si no se usó una shell previa: sudo -i / su registran la shell, no lo hecho dentro), historiales (editables). Con FreeIPA/LDAP revisar además el servidor.\n' ;;
    esac
  } >"$r"
  usuarios_con_acceso "$f" "$EVID/.banderas-rojas" >>"$r"
  ESTADO[2]="ok"
  say "Paso 2 listo → $f"; cat "$r"
}
paso_03_ssh() {
  local f="$EVID/03-ssh-hardening.txt" r="$EVID/03-resumen.txt"; : >"$f"; : >"$r"
  if ! have sshd; then
    echo "sshd no instalado: no aplica" | tee -a "$f" >"$r"; ESTADO[3]="ok"; say "Paso 3: sshd no instalado"; return
  fi
  local cfg="$EVID/03-sshd-T.txt"
  sshd -T -C user=root,host=localhost,addr=127.0.0.1 >"$cfg" 2>>"$f" || run "$f" echo "sshd -T falló (ver arriba)"
  run "$f" sshd -V
  run "$f" bash -c 'stat -c "%a %U:%G %n" /etc/ssh/sshd_config /etc/ssh/sshd_config.d /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub 2>&1'
  run "$f" bash -c 'ls -la /etc/ssh/sshd_config.d 2>&1; grep -nE "^[[:space:]]*(Include|Match)" /etc/ssh/sshd_config'
  run "$f" bash -c 'cat /etc/issue.net 2>&1 | head -n 5'

  # Tabla CIS L2: directiva | regla | valor requerido. Reglas: eq (igual), le (<=), gt (>0), ne (distinto),
  # nocontain (lista sin ninguno de los patrones débiles).
  local rules=(
    "permitrootlogin|eq|no"
    "passwordauthentication|eq|no"
    "permitemptypasswords|eq|no"
    "pubkeyauthentication|eq|yes"
    "hostbasedauthentication|eq|no"
    "ignorerhosts|eq|yes"
    "strictmodes|eq|yes"
    "usepam|eq|yes"
    "permituserenvironment|eq|no"
    "x11forwarding|eq|no"
    "allowtcpforwarding|eq|no"
    "allowagentforwarding|eq|no"
    "permittunnel|eq|no"
    "gssapiauthentication|eq|no"
    "kerberosauthentication|eq|no"
    "loglevel|in|verbose,info"
    "maxauthtries|le|4"
    "logingracetime|le|60"
    "maxsessions|le|10"
    "clientaliveinterval|gt|0"
    "clientalivecountmax|le|3"
    "banner|ne|none"
    "ciphers|nocontain|3des|cbc|arcfour|rc4|blowfish|cast128"
    "macs|nocontain|md5|sha1-|hmac-sha1$|hmac-sha1,|umac-64|96"
    "kexalgorithms|nocontain|group1-|group14-sha1|group-exchange-sha1"
  )
  local fail=0 total=0 line d rule val act ok pats
  {
    printf '== CIS L2 SSH (%s) — valores de sshd -T con Match root ==\n' "$HOST"
    printf '%-26s %-10s %-28s %s\n' DIRECTIVA ESTADO ACTUAL REQUERIDO
  } >"$r"
  for line in "${rules[@]}"; do
    IFS='|' read -r d rule val pats <<<"$line"
    act="$(awk -v k="$d" '$1==k{$1="";sub(/^ /,"");print;exit}' "$cfg" 2>/dev/null)"; act="${act,,}"
    ok="FAIL"; total=$((total+1))
    if [ -z "$act" ]; then ok="NODET"
    else
      case "$rule" in
        eq) [ "$act" = "$val" ] && ok="OK" ;;
        in) case ",$val," in *",$act,"*) ok="OK" ;; esac ;;
        le) [[ "$act" =~ ^[0-9]+$ ]] && [ "$act" -le "$val" ] && ok="OK" ;;
        gt) [[ "$act" =~ ^[0-9]+$ ]] && [ "$act" -gt "$val" ] && ok="OK" ;;
        ne) [ "$act" != "$val" ] && ok="OK" ;;
        nocontain) ok="OK"; local p; for p in "$val" ${pats//|/ }; do
                     printf '%s' "$act" | grep -qiE -- "$p" && { ok="FAIL"; break; }; done ;;
      esac
    fi
    [ "$ok" = "OK" ] || fail=$((fail+1))
    printf '%-26s %-10s %-28s %s %s\n' "$d" "$ok" "$(printf '%s' "$act" | cut -c1-28)" "$rule" "$val${pats:+|$pats}" >>"$r"
  done
  {
    printf 'Incumplen o sin determinar: %s de %s\n' "$fail" "$total"
    printf 'Nota: ciphers/macs/kex se evalúan por patrones débiles (grep); revisar a mano el detalle en %s\n' "$cfg"
    printf 'Detalle: %s\n' "$f"
  } >>"$r"
  ESTADO[3]="ok"
  say "Paso 3 listo → $f"; cat "$r"
}
paso_04_sudo() {
  local f="$EVID/04-sudo-pam-su.txt" r="$EVID/04-resumen.txt"; : >"$f"; : >"$r"
  local sd; sd="$(grep -rhvE '^[[:space:]]*(#|$)' /etc/sudoers /etc/sudoers.d 2>/dev/null)"
  printf '%s\n' "$sd" >"$EVID/04-sudoers-efectivo.txt"

  run "$f" bash -c 'stat -c "%a %U:%G %n" /etc/sudoers /etc/sudoers.d /etc/sudoers.d/* /etc/pam.d/su /etc/shadow /etc/gshadow /etc/passwd /etc/group 2>&1'
  have visudo && run "$f" visudo -c
  have sudo && run "$f" sudo -V
  run "$f" bash -c 'grep -RnE "NOPASSWD|!authenticate|ALL[[:space:]]*=[[:space:]]*\(ALL(:ALL)?\)[[:space:]]*ALL|Defaults" /etc/sudoers /etc/sudoers.d 2>&1 | grep -v ":[[:space:]]*#"'
  run "$f" bash -c 'getent group sudo wheel admin root'
  run "$f" bash -c 'grep -nE "pam_wheel|pam_rootok|pam_securetty|pam_faillock|pam_tally2|pwquality|pam_unix" /etc/pam.d/su /etc/pam.d/su-l /etc/pam.d/sudo /etc/pam.d/sshd /etc/pam.d/common-auth /etc/pam.d/system-auth /etc/pam.d/password-auth 2>&1'
  run "$f" bash -c 'cat /etc/security/pwquality.conf 2>&1 | grep -vE "^[[:space:]]*(#|$)"; cat /etc/security/faillock.conf 2>&1 | grep -vE "^[[:space:]]*(#|$)"'
  run "$f" bash -c 'grep -E "^(PASS_MAX_DAYS|PASS_MIN_DAYS|PASS_WARN_AGE|UMASK|ENCRYPT_METHOD|SU_WHEEL_ONLY|LOGIN_RETRIES)" /etc/login.defs'
  run "$f" bash -c 'getent passwd root; passwd -S root 2>&1; chage -l root 2>&1'
  run "$f" bash -c 'cat /etc/securetty 2>&1 | head -n 20'
  run "$f" bash -c 'grep -nE "TMOUT|umask|^(export )?PATH" /root/.bashrc /root/.profile /etc/profile /etc/profile.d/* /etc/bash.bashrc /etc/bashrc 2>&1'
  run "$f" bash -c 'echo "PATH de root:"; echo "$PATH" | tr ":" "\n" | grep -nE "^\.?$|^\." '
  # Cuentas
  run "$f" bash -c 'awk -F: "(\$2==\"\" ){print \"SIN PASSWORD: \" \$1}" /etc/shadow 2>&1'
  run "$f" bash -c 'awk -F: "\$3==0{print \"UID0: \" \$1}" /etc/passwd; cut -d: -f3 /etc/passwd | sort | uniq -d | sed "s/^/UID duplicado: /"'
  run "$f" bash -c 'awk -F: "\$3>=1000 && \$7!~/nologin|false/ {print \$1\":\"\$3\":\"\$7}" /etc/passwd'
  run "$f" bash -c 'awk -F: "{if(\$2!~/^(\*|!|!!|!\*)\$/) print \$1\" lastchg=\"\$3\" max=\"\$5}" /etc/shadow 2>&1'
  run "$f" bash -c 'grep -RE "^[^#]*(NOPASSWD)" /etc/sudoers /etc/sudoers.d 2>&1 | cut -d: -f1 | sort -u'

  # Evaluación mecánica
  local n=0 bad=0
  chk() { n=$((n+1)); [ "$2" = "OK" ] || bad=$((bad+1)); printf '%-44s %-8s %s\n' "$1" "$2" "$3" >>"$r" || :; }
  printf '== CIS L2 sudo/PAM/su/root (%s) ==\n%-44s %-8s %s\n' "$HOST" CONTROL ESTADO DETALLE >"$r"
  if [ ! -r /etc/sudoers ]; then
    chk "sudoers legible (ejecutar como root)" NODET "sin lectura: controles sudo no evaluados"
  elif have sudo; then
    defon() { printf '%s\n' "$sd" | grep -E "^[[:space:]]*Defaults[^#]*(^|[[:space:],])$1([[:space:],=]|$)" | grep -vE "![[:space:]]*$1" | grep -q .; }
    defon use_pty && chk "sudo use_pty" OK "" || chk "sudo use_pty" FAIL "falta Defaults use_pty (o está negado con !)"
    defon logfile && chk "sudo logfile" OK "" || chk "sudo logfile" FAIL "falta Defaults logfile (CIS 5.2.3) o está negado"
    printf '%s' "$sd" | grep -qE 'NOPASSWD|!authenticate' && chk "sudo sin NOPASSWD/!authenticate" FAIL "$(printf '%s' "$sd" | grep -cE 'NOPASSWD|!authenticate') regla(s)" || chk "sudo sin NOPASSWD/!authenticate" OK ""
    printf '%s' "$sd" | grep -qE 'timestamp_timeout[[:space:]]*=[[:space:]]*(-1|[6-9]|[1-9][0-9])' && chk "sudo timestamp_timeout <=5" FAIL "" || chk "sudo timestamp_timeout <=5" OK "(defecto 5 o menor)"
  else
    chk "sudo instalado" NODET "sudo no instalado"
  fi
  grep -E '^[[:space:]]*auth[[:space:]]+required[[:space:]]+pam_wheel\.so' /etc/pam.d/su 2>/dev/null | grep -q 'use_uid' && ! grep -E '^[[:space:]]*auth[[:space:]]+(sufficient|required)[[:space:]]+pam_wheel\.so.*trust' /etc/pam.d/su 2>/dev/null | grep -q . \
    && chk "su restringido (auth required pam_wheel use_uid)" OK "" || chk "su restringido (auth required pam_wheel use_uid)" FAIL "pam_wheel ausente, no required, sin use_uid o con trust"
  local rp; rp="$(passwd -S root 2>/dev/null | awk '{print $2}')"
  [ -n "$rp" ] && chk "estado password de root" OK "passwd -S: $rp (L=bloqueada, P=activa; decisión de política)" || chk "estado password de root" NODET ""
  [ "$(awk -F: '$3==0{c++}END{print c+0}' /etc/passwd)" = 1 ] && chk "único UID 0" OK "" || chk "único UID 0" FAIL "$(awk -F: '$3==0{printf "%s ",$1}' /etc/passwd)"
  [ -z "$(awk -F: '$2==""{print $1}' /etc/shadow 2>/dev/null)" ] && chk "sin cuentas con password vacío" OK "" || chk "sin cuentas con password vacío" FAIL "$(awk -F: '$2==""{printf "%s ",$1}' /etc/shadow 2>/dev/null)"
  local sp so; sp="$(stat -c %a /etc/shadow 2>/dev/null)"; so="$(stat -c %U:%G /etc/shadow 2>/dev/null)"
  [ -n "$sp" ] && [ "$((8#$sp))" -le "$((8#640))" ] && [ "${so%%:*}" = root ] && chk "/etc/shadow <=640 y dueño root" OK "$sp $so" || chk "/etc/shadow <=640 y dueño root" FAIL "${sp:-?} ${so:-?}"
  local pm; pm="$(awk '$1=="PASS_MAX_DAYS"{print $2}' /etc/login.defs 2>/dev/null)"
  [ -n "$pm" ] && [ "$pm" -le 365 ] 2>/dev/null && chk "PASS_MAX_DAYS <=365" OK "$pm" || chk "PASS_MAX_DAYS <=365" FAIL "${pm:-no definido}"
  { grep -qE '^[^#]*pam_faillock\.so' /etc/pam.d/* 2>/dev/null || grep -qE '^[^#]*pam_tally2\.so' /etc/pam.d/* 2>/dev/null; } \
    && grep -qE '^[[:space:]]*deny[[:space:]]*=' /etc/security/faillock.conf 2>/dev/null && chk "bloqueo por intentos (faillock en PAM + deny)" OK "" \
    || chk "bloqueo por intentos (faillock en PAM + deny)" FAIL "pam_faillock no está en la pila PAM o falta deny= activo (faillock.conf solo con comentarios no cuenta)"
  local ml; ml="$(grep -rhE '^[[:space:]]*minlen[[:space:]]*=' /etc/security/pwquality.conf /etc/security/pwquality.conf.d 2>/dev/null | tail -n 1 | tr -dc 0-9)"
  grep -qE '^[^#]*pam_pwquality\.so' /etc/pam.d/* 2>/dev/null && [ -n "$ml" ] && [ "$ml" -ge 14 ] && chk "pwquality en PAM, minlen >=14" OK "minlen=$ml" || chk "pwquality en PAM, minlen >=14" FAIL "minlen=${ml:-no definido}; pam_pwquality debe estar activo"
  printf 'Incumplen o sin determinar: %s de %s\nDetalle: %s\n' "$bad" "$n" "$f" >>"$r"
  ESTADO[4]="ok"
  say "Paso 4 listo → $f"; cat "$r"
}
# --- paso 5: firewall --------------------------------------------------------
# Solo lectura. Detecta motores activos, evalúa política por defecto (CIS 3.5)
# y lista los puertos en escucha no-loopback para cruzarlos con las reglas.
paso_05_firewall() {
  local f="$EVID/05-firewall.txt" r="$EVID/05-resumen.txt"; : >"$f"
  local n=0 bad=0 act=0 pol_ok=0
  chk() { n=$((n+1)); [ "$2" = "OK" ] || bad=$((bad+1)); printf '%-44s %-8s %s\n' "$1" "$2" "$3" >>"$r" || :; }
  printf '== CIS L2 firewall (%s) ==\n%-44s %-8s %s\n' "$HOST" CONTROL ESTADO DETALLE >"$r"

  # Motores: instalado vs activo (no se asume nada por la sola presencia).
  local e
  for e in nftables ufw firewalld iptables netfilter-persistent pve-firewall; do
    have systemctl && printf '%s active=%s enabled=%s\n' "$e" \
      "$(systemctl is-active "$e" 2>&1)" "$(systemctl is-enabled "$e" 2>&1)" >>"$f"
  done

  # nftables
  if have nft; then
    run "$f" nft list ruleset
    local nr; nr="$(nft list ruleset 2>/dev/null)"
    if [ -n "$nr" ]; then
      act=$((act+1))
      printf '%s' "$nr" | grep -E 'hook input' | grep -q 'policy drop' \
        && pol_ok=1 && chk "nft chain input policy drop" OK "" \
        || { printf '%s' "$nr" | grep -qE 'hook input' \
             && chk "nft chain input policy drop" FAIL "hook input sin policy drop (¿drop final en regla?: revisar 05-firewall.txt)" \
             || chk "nft chain input policy drop" FAIL "sin cadena con hook input"; }
    fi
  fi
  # iptables / ip6tables
  local ipt
  for ipt in iptables ip6tables; do
    have "$ipt" || continue
    # Solo backend legacy cargado: `iptables -S` podría cargar módulos del kernel en otro caso.
    # Con iptables-nft las reglas ya se evalúan por nft (ver arriba).
    local tf=/proc/net/ip_tables_names; [ "$ipt" = ip6tables ] && tf=/proc/net/ip6_tables_names
    [ -e "$tf" ] || { printf "%s: sin backend legacy cargado (se evalúa por nft)\n" "$ipt" >>"$f"; continue; }
    run "$f" "$ipt" -S
    local pr; pr="$("$ipt" -S 2>/dev/null | awk '$1=="-P"&&$2=="INPUT"{print $3}')"
    if [ -n "$pr" ]; then
      # Cuentan solo reglas propias de INPUT (no las de fail2ban/docker/VPN)
      [ "$("$ipt" -S INPUT 2>/dev/null | grep '^-A' | grep -vcE 'f2b-|DOCKER|ts-input')" -gt 0 ] || [ "$pr" = DROP ] && act=$((act+1))
      [ "$pr" = DROP ] || [ "$pr" = REJECT ] \
        && { pol_ok=1; chk "$ipt INPUT policy DROP" OK ""; } \
        || chk "$ipt INPUT policy DROP" FAIL "policy=$pr (si hay DROP final por regla, validar a mano)"
    fi
  done
  # ufw
  if have ufw; then
    run "$f" ufw status verbose
    if ufw status 2>/dev/null | grep -q 'Status: active'; then
      act=$((act+1))
      ufw status verbose 2>/dev/null | grep -qE 'Default: (deny|reject) \(incoming\)' \
        && { pol_ok=1; chk "ufw default deny incoming" OK ""; } || chk "ufw default deny incoming" FAIL ""
    fi
  fi
  # firewalld
  if have firewall-cmd; then
    run "$f" firewall-cmd --state
    run "$f" firewall-cmd --list-all-zones
    if [ "$(firewall-cmd --state 2>/dev/null)" = running ]; then
      act=$((act+1))
      local z t; z="$(firewall-cmd --get-default-zone 2>/dev/null)"
      t="$(firewall-cmd --permanent --zone="$z" --get-target 2>/dev/null)"
      case "$t" in default|DROP|REJECT) pol_ok=1; chk "firewalld zona $z" OK "target=$t" ;; *) chk "firewalld zona $z" FAIL "target=$t" ;; esac
    fi
  fi
  # Proxmox
  if have pve-firewall; then
    run "$f" pve-firewall status
    run "$f" bash -c 'cat /etc/pve/firewall/cluster.fw /etc/pve/local/host.fw 2>&1'
    pve-firewall status 2>/dev/null | grep -q 'Status: enabled' && act=$((act+1)) \
      && { grep -qE 'policy_in: *(DROP|REJECT)' /etc/pve/firewall/cluster.fw 2>/dev/null && { pol_ok=1; chk "PVE policy_in DROP" OK ""; } || chk "PVE policy_in DROP" FAIL "cluster.fw sin policy_in DROP/REJECT"; }
  fi

  [ "$act" -ge 1 ] && chk "firewall activo (motores: $act)" OK "" || chk "firewall activo" FAIL "ningún motor con reglas/activo"
  [ "$act" -gt 2 ] && chk "motores activos <=2" FAIL "$act motores activos: riesgo de conflicto/solapamiento"
  [ "$pol_ok" -eq 1 ] || chk "política por defecto deny entrante" FAIL "ninguna política DROP/deny detectada"

  # Escucha no-loopback (cruce manual con reglas: exposición real)
  { printf '\n== Puertos en escucha NO loopback ==\n'
    ss -tulnp 2>/dev/null | tail -n +2 | awk '$5!~/^(127\.|\[::1\]|::1)/{print $1, $5, $7}'
  } >>"$f"
  ss -tulnp 2>/dev/null | tail -n +2 | awk '$5!~/^(127\.|\[::1\]|::1)/{print $1, $5, $7}' | sed 's/^/  expuesto: /' >>"$r"
  printf 'Incumplen o sin determinar: %s de %s\nDetalle: %s\n' "$bad" "$n" "$f" >>"$r"
  ESTADO[5]="ok"
  say "Paso 5 listo → $f"; cat "$r"
}
# --- paso 6: fail2ban --------------------------------------------------------
# Solo lectura. Cruza servicios en escucha (por nombre de proceso) con las
# jaulas activas: una jaula por servicio protegible. El mapeo es heurístico:
# lo no mapeado se lista como "sin regla conocida" para decisión manual.
paso_06_fail2ban() {
  local f="$EVID/06-fail2ban.txt" r="$EVID/06-resumen.txt"; : >"$f"
  local n=0 bad=0
  chk() { n=$((n+1)); [ "$2" = "OK" ] || bad=$((bad+1)); printf '%-44s %-8s %s\n' "$1" "$2" "$3" >>"$r" || :; }
  printf '== CIS L2 / Fail2ban (%s) ==\n%-44s %-8s %s\n' "$HOST" CONTROL ESTADO DETALLE >"$r"

  if ! have fail2ban-client; then
    chk "fail2ban instalado" "NO-INST." "Hallazgo de la auditoría, no un error del script: fail2ban-client no existe. Recomendación: instalarlo (requiere aprobación)"
    ESTADO[6]="ok"; say "Paso 6 listo → $r"; cat "$r"; return
  fi
  have systemctl && run "$f" systemctl status fail2ban --no-pager
  run "$f" fail2ban-client version
  run "$f" fail2ban-client status
  local act; act="$(systemctl is-active fail2ban 2>&1)"
  [ "$act" = active ] && chk "servicio fail2ban activo" OK "" || chk "servicio fail2ban activo" FAIL "is-active=$act"
  have systemctl && [ "$(systemctl is-enabled fail2ban 2>&1)" = enabled ] \
    && chk "fail2ban habilitado al arranque" OK "" || chk "fail2ban habilitado al arranque" FAIL ""

  # Jaulas activas y su configuración efectiva
  local jails j k
  jails="$(fail2ban-client status 2>/dev/null | sed -n 's/.*Jail list:[[:space:]]*//p' | tr -d ',')"
  for j in $jails; do
    run "$f" fail2ban-client status "$j"
    for k in maxretry findtime bantime; do run "$f" fail2ban-client get "$j" "$k"; done
  done
  run "$f" bash -c 'fail2ban-client -d 2>&1 | grep -E "banaction|ignoreip" | sort -u'
  run "$f" bash -c 'ls -l /etc/fail2ban/jail.local /etc/fail2ban/jail.d/ 2>&1'
  [ -n "$jails" ] && chk "jaulas activas" OK "$(printf '%s' "$jails" | wc -w): $jails" || chk "jaulas activas" FAIL "ninguna"

  # ignoreip: rangos amplios anulan la protección
  local ig="" bw=""
  for j in $jails; do
    ig="$(fail2ban-client get "$j" ignoreip 2>/dev/null | tr '\n' ' ')"
    printf '%s' "$ig" | grep -qE '(^|[ ,])(0\.0\.0\.0/0|10\.0\.0\.0/8|172\.16\.0\.0/12|192\.168\.0\.0/16)' && bw="$bw $j"
  done
  if [ -z "$jails" ]; then chk "ignoreip sin rangos amplios" NODET "sin jaulas"
  elif [ -n "$bw" ]; then chk "ignoreip sin rangos amplios" FAIL "rangos amplios en:$bw"
  else chk "ignoreip sin rangos amplios" OK ""; fi

  # Cruce servicio en escucha -> jaula esperada (proceso:jaulas aceptables)
  local procs map p want hit
  procs="$(ss -tlnp 2>/dev/null | tail -n +2 | awk '$4!~/^(127\.|\[::1\])/' | grep -o '(("[^"]*"' | tr -d '("' | sort -u)"
  printf '\n== Servicios en escucha (no loopback) y jaula esperada ==\n' >>"$f"
  map='sshd:sshd nginx:nginx-http-auth|nginx-botsearch|nginx-limit-req apache2:apache-auth|apache-badbots httpd:apache-auth|apache-badbots postfix:postfix|postfix-sasl master:postfix|postfix-sasl dovecot:dovecot vsftpd:vsftpd proftpd:proftpd pure-ftpd:pure-ftpd mysqld:mysqld-auth mariadbd:mysqld-auth named:named-refused asterisk:asterisk pveproxy:proxmox exim4:exim'
  for p in $procs; do
    want="$(printf '%s\n' $map | awk -F: -v p="$p" '$1==p{print $2}')"
    if [ -z "$want" ]; then
      printf 'SIN_REGLA_CONOCIDA %s (decidir a mano si es protegible)\n' "$p" | tee -a "$f" >>"$r"; continue
    fi
    hit=""; for j in $jails; do printf '%s' "$j" | grep -qE "^($want)$" && hit="$j"; done
    printf '%s -> esperada(s): %s | activa: %s\n' "$p" "$want" "${hit:-NINGUNA}" >>"$f"
    [ -n "$hit" ] && chk "jaula para $p" OK "$hit" || chk "jaula para $p" FAIL "esperada: $want"
  done
  printf '%s' "$jails" | grep -qw recidive && chk "jaula recidive (L2)" OK "" || chk "jaula recidive (L2)" FAIL "reincidentes sin ban prolongado"

  printf 'Incumplen o sin determinar: %s de %s\nDetalle: %s\n' "$bad" "$n" "$f" >>"$r"
  ESTADO[6]="ok"
  say "Paso 6 listo → $f"; cat "$r"
}
# --- paso 7: Lynis (tarball vendorizado, no se instala) -----------------------
# Busca vendor/lynis junto al script. Verifica SHA256 (y GPG si hay gpg, con
# keyring aislado en la evidencia), extrae en la carpeta de evidencia y corre
# la auditoría. Obsolescencia: se evalúa el SO (EOL) y la edad del Lynis.
paso_07_lynis() {
  local f="$EVID/07-lynis.txt" r="$EVID/07-resumen.txt"; : >"$f"
  local n=0 bad=0
  chk() { n=$((n+1)); [ "$2" = "OK" ] || bad=$((bad+1)); printf '%-44s %-8s %s\n' "$1" "$2" "$3" >>"$r" || :; }
  printf '== Lynis (%s) ==\n%-44s %-8s %s\n' "$HOST" CONTROL ESTADO DETALLE >"$r"
  local here v tb
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; v="$here/vendor/lynis"
  # Valores FIJADOS en el script: el archivo verificado es exactamente el que se ejecuta.
  local LY_TGZ="lynis-3.1.7.tar.gz" LY_SHA="b5314a07fd85fa3ffc7da57b508f0108ec3280d84e4af823f805d95cbbc2428c"
  local LY_FPR="84FAA9983B24AEF24D6C87F1FEBB7D1812576482"
  tb="$v/$LY_TGZ"; [ -f "$tb" ] || tb=""
  if [ -z "$tb" ]; then
    chk "tarball vendorizado presente" FAIL "falta $v/lynis-3.1.7.tar.gz: copiar vendor/lynis/ junto al script (o instalar Lynis oficial y validar versión)"
    ESTADO[7]="ok"; say "Paso 7: sin Lynis → $r"; cat "$r"; return
  fi
  chk "tarball vendorizado presente" OK "$(basename "$tb")"

  # Integridad: SHA256 fijado en el script (no se confía en SHA256SUMS de la misma carpeta).
  if [ "$(sha256sum "$tb" | cut -d' ' -f1)" = "$LY_SHA" ]; then chk "SHA256 del tarball (fijado)" OK ""
  else chk "SHA256 del tarball (fijado)" FAIL "no coincide con el valor fijado: NO se ejecuta"; ESTADO[7]="ok"; say "Paso 7: integridad fallida"; cat "$r"; return; fi
  # Firma GPG OBLIGATORIA: keyring aislado, huella primaria fijada (VALIDSIG).
  if ! have gpg || [ ! -f "$tb.asc" ] || [ ! -f "$v/cisofy-software.pub" ]; then
    chk "firma GPG del tarball" FAIL "falta gpg, .asc o .pub: NO se ejecuta (instalar gpg en el host o verificar fuera de línea)"; ESTADO[7]="ok"; cat "$r"; return
  fi
  local gh="$EVID/.gnupg" st; mkdir -p "$gh" && chmod 700 "$gh"
  GNUPGHOME="$gh" gpg --batch --quiet --import "$v/cisofy-software.pub" >>"$f" 2>&1
  st="$(GNUPGHOME="$gh" gpg --batch --status-fd 1 --verify "$tb.asc" "$tb" 2>>"$f")"
  GNUPGHOME="$gh" gpgconf --kill all >/dev/null 2>&1; rm -rf "$gh"
  printf '%s\n' "$st" >>"$f"
  if printf '%s\n' "$st" | grep -qE "^\[GNUPG:\] VALIDSIG .* ${LY_FPR}\$"; then chk "firma GPG (huella fijada)" OK "$LY_FPR"
  else chk "firma GPG (huella fijada)" FAIL "firma inválida o huella distinta: NO se ejecuta"; ESTADO[7]="ok"; cat "$r"; return; fi

  # Extracción en la carpeta de evidencia (root, sin heredar dueños)
  local d="$EVID/lynis-run"; mkdir -p "$d" && tar -xzf "$tb" -C "$d" --no-same-owner >>"$f" 2>&1 \
    && chmod -R go-w "$d" || { chk "extracción" FAIL ""; ESTADO[7]="ok"; cat "$r"; return; }
  local ly="$d/lynis"
  [ -x "$ly/lynis" ] || { chk "extracción" FAIL "no existe $ly/lynis"; ESTADO[7]="ok"; cat "$r"; return; }

  # Obsolescencia del SO
  local id vid pretty; id="$(. /etc/os-release 2>/dev/null; echo "${ID:-?}")"
  vid="$(. /etc/os-release 2>/dev/null; echo "${VERSION_ID:-?}")"
  pretty="$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-?}")"
  printf 'SO: %s (id=%s version=%s)\n' "$pretty" "$id" "$vid" >>"$f"
  case "$id:$vid" in
    centos:7*|rhel:7*|ol:7*) chk "SO soportado" FAIL "$pretty: fin de soporte (CentOS 7 EOL 2024-06-30); Lynis y paquetes pueden estar obsoletos" ;;
    centos:6*|debian:9*|debian:10*|ubuntu:16*|ubuntu:18*) chk "SO soportado" FAIL "$pretty: sin soporte upstream" ;;
    *) chk "SO soportado" NODET "$pretty: verificar fecha EOL en la distro [D]" ;;
  esac
  local bv; bv="$(bash --version | head -1)"; printf 'bash: %s\n' "$bv" >>"$f"

  # Perfil propio: sin consulta DNS de versión (skip-upgrade-test), sin pruebas que salen a red
  # (NETW-2705 dig a nameservers) ni refrescan metadatos (PKGS-7383 yum repolist).
  # Lynis AÚN escribe /var/run/lynis.pid y temporales en /tmp (se borran al terminar); no modifica config.
  cp "$ly/default.prf" "$ly/auditoria.prf" && printf '\nskip-upgrade-test=yes\nskip-test=NETW-2705\nskip-test=PKGS-7383\n' >>"$ly/auditoria.prf"
  # Ejecución (solo lectura; logs y reporte en la evidencia)
  local rep="$EVID/lynis-report.dat" lg="$EVID/lynis.log"
  ( cd "$ly" && ./lynis audit system --no-colors --quiet --profile "$ly/auditoria.prf" \
      --logfile "$lg" --report-file "$rep" ) </dev/null >"$EVID/07-lynis-stdout.txt" 2>&1
  local rc=$?; printf 'lynis rc=%s\n' "$rc" >>"$f"
  if [ ! -s "$rep" ]; then chk "ejecución de Lynis" FAIL "sin reporte (rc=$rc): ver 07-lynis-stdout.txt"
  else
    chk "ejecución de Lynis" OK "rc=$rc"
    local ver hi nw ns
    ver="$(sed -n 's/^lynis_version=//p' "$rep" | head -1)"
    hi="$(sed -n 's/^hardening_index=//p' "$rep" | head -1)"
    nw="$(grep -c '^warning\[\]=' "$rep")"; ns="$(grep -c '^suggestion\[\]=' "$rep")"
    printf '%s' "$ver" | grep -q '^3\.1\.7' && chk "versión de Lynis ejecutada" OK "$ver" || chk "versión de Lynis ejecutada" FAIL "esperada 3.1.7, reporte: ${ver:-?}"
    [ -n "$hi" ] && chk "hardening_index" OK "$hi/100 (referencia, no es CIS)" || chk "hardening_index" NODET ""
    [ "$nw" -eq 0 ] && chk "warnings de Lynis" OK "0" || chk "warnings de Lynis" FAIL "$nw (ver abajo)"
    chk "suggestions de Lynis" NODET "$ns (revisar lynis-report.dat)"
    { printf '\n== Warnings ==\n'; sed -n 's/^warning\[\]=/  /p' "$rep"; } >>"$r"
  fi
  printf 'Incumplen o sin determinar: %s de %s\nDetalle: %s\n' "$bad" "$n" "$f" >>"$r"
  ESTADO[7]="ok"
  say "Paso 7 listo → $f"; cat "$r"
}
# --- actividad 30 dias (paso 8: solo lectura, fechas completas o no entra) -------------------
# Fuente de comandos: auditd (USER_CMD) si hay registros; si no, el registro de sudo. Se suman los
# inicios de sesión (last) y el .bash_history (que el usuario puede editar: "no verificable").
# Solo entran a la tabla las filas con fecha y hora completas. Sin fecha: hallazgo, no evidencia.
ACT_DIAS=30

# act_auditd DESDE → ts<TAB>usuario<TAB>comando
act_auditd() {
  have ausearch || return 0
  ausearch -m USER_CMD -i 2>/dev/null | tr "'" ' ' | awk -v d="$1" '
    /type=USER_CMD/ {
      ts=""; u=""; c=""
      if (match($0, /audit\([0-9][0-9]\/[0-9][0-9]\/[0-9][0-9][0-9][0-9] [0-9:]+/)) {
        s=substr($0, RSTART+6, RLENGTH-6)
        ts=substr(s,7,4) "-" substr(s,1,2) "-" substr(s,4,2) " " substr(s,12,8)
      }
      if (match($0, / auid=[^ ]+/)) u=substr($0, RSTART+6, RLENGTH-6)
      if (match($0, / cmd=.* terminal=/)) c=substr($0, RSTART+5, RLENGTH-15)
      else if (match($0, / cmd=.* res=/)) c=substr($0, RSTART+5, RLENGTH-10)
      if (ts!="" && u!="" && c!="" && ts>=d) { gsub(/\t/," ",c); print ts "\t" u "\t" c }
    }'
}

# act_sudo DESDE → ts<TAB>usuario<TAB>comando (journal con fecha ISO; si no, auth.log con fecha ISO)
act_sudo() {
  local src=""
  have journalctl && src="$(journalctl _COMM=sudo --since "$ACT_DIAS days ago" -o short-iso --no-pager 2>/dev/null)"
  printf '%s\n' "$src" | awk '/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/{x=1} END{exit !x}' \
    || src="$(zcat -f $AUTH_LOGS 2>/dev/null)"
  printf '%s\n' "$src" | awk -v d="$1" '
    /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:]+/ && /COMMAND=/ {
      if (!match($0, /sudo(\[[0-9]+\])?: +[A-Za-z0-9._-]+ : /)) next
      u=substr($0, RSTART, RLENGTH); sub(/^sudo(\[[0-9]+\])?: +/,"",u); sub(/ : $/,"",u)
      c=substr($0, index($0,"COMMAND=")+8); gsub(/\t/," ",c)
      ts=substr($0,1,10) " " substr($0,12,8)
      if (ts>=d) print ts "\t" u "\t" c
    }'
}

# act_logins DESDE → ts<TAB>usuario<TAB>"login tty [desde host]"  (last -F trae la fecha completa)
act_logins() {
  have last || return 0
  last -F -w 2>/dev/null | awk -v d="$1" '
    BEGIN { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", M, " "); for (i=1;i<=12;i++) N[M[i]]=i }
    $1=="reboot" || $1=="shutdown" || $1=="wtmp" || $1=="btmp" || NF<6 { next }
    { k=0
      for (i=2;i<=NF-4;i++) if ($i ~ /^(Mon|Tue|Wed|Thu|Fri|Sat|Sun)$/ && ($(i+1) in N)) { k=i; break }
      if (!k) next
      h=""; for (i=3;i<k;i++) h=h (h==""?"":" ") $i
      ts=sprintf("%04d-%02d-%02d %s", $(k+4), N[$(k+1)], $(k+2), $(k+3))
      if (ts>=d) print ts "\t" $1 "\t" "login " $2 (h!="" ? " desde " h : "")
    }'
}

# act_history DESDE → ts<TAB>usuario<TAB>comando (solo los que traen fecha, #epoch de HISTTIMEFORMAT).
# Los comandos sin fecha no entran: van a $EVID/.act-sinfecha (usuario<TAB>comando) para el hallazgo.
act_history() {
  local u h f tmp="$EVID/.act-h"
  : >"$EVID/.act-sinfecha"; : >"$tmp"
  awk -F: '$1!="" && $7!~/(nologin|false)$/ {print $1"\t"$6}' "${PASSWD_F:-/etc/passwd}" 2>/dev/null \
  | while IFS=$'\t' read -r u h; do
      [ "$u" = root ] && h="${ROOT_HOME:-/root}"
      f="$h/.bash_history"; [ -r "$f" ] || continue
      awk -v u="$u" -v out="$EVID/.act-sinfecha" '
        /^#[0-9]+$/ && length($0)>=10 && length($0)<=12 { e=substr($0,2); next }
        /^[[:space:]]*$/ { next }
        { c=$0; gsub(/\t/," ",c)
          if (e!="") print e "\t" u "\t" c; else print u "\t" c >> out
          e="" }' "$f"
    done >"$tmp"
  if [ -s "$tmp" ]; then
    cut -f1 "$tmp" | sed 's/^/@/' >"$tmp.e"
    date -f "$tmp.e" '+%F %T' 2>/dev/null | paste -d '\t' - <(cut -f2- "$tmp") | awk -F'\t' -v d="$1" '$1>=d'
  fi
  rm -f "$tmp" "$tmp.e"
}

# act_claves: lee usuario<TAB>fecha<TAB>comando e imprime los que traen una clave (en claro).
act_claves() {
  awk -F'\t' '
    function pal(c,  a, x) { split(c, a, " "); x=a[1]; if (x=="sudo") x=a[2]; sub(/.*\//, "", x); return x }
    { c=$3; lc=tolower(c); hit=0; x=pal(c)
      if (x ~ /^(mysql|mysqldump|mysqladmin|mariadb)$/ && c ~ / -p[^ ]/) hit=1
      if (lc ~ /--(password|passwd|pass)[= ][^ ]+/) hit=1
      if (lc ~ /(password|passwd|secret|token|api_key|apikey|api-key)=[^ ]+/) hit=1
      if (x=="sshpass" && c ~ / -p /) hit=1
      if (c ~ /:\/\/[^\/ :@]+:[^\/ @]+@/) hit=1
      if ((x=="curl" || x=="wget") && c ~ /(^| )-u [^ :]+:[^ ]+/) hit=1
      if (lc ~ /bearer [a-z0-9._~+\/=-]+/) hit=1
      if (hit) print $1 "\t" $2 "\t" c
    }' | sort -u
}

paso_08_actividad() {
  local f="$EVID/08-actividad-30-dias.md" t="$EVID/08-actividad-30-dias.tsv" w="$EVID/.act-filas"
  local d a s l h tiene_auditd="no" fuentes="" claves sf
  # Como root la ventana no se toma del entorno (H4): ACT_DESDE solo se acepta sin privilegios (pruebas).
  if [ "$EUID" -eq 0 ]; then d="$(date -d "$ACT_DIAS days ago" '+%F %T')"
  else d="${ACT_DESDE:-$(date -d "$ACT_DIAS days ago" '+%F %T')}"; fi
  : >"$w"
  agrega() { [ -n "$2" ] && { printf '%s\n' "$2" | awk -F'\t' -v s="$1" -v v="$3" '{print $0 "\t" s "\t" v}' >>"$w"; fuentes="$fuentes $1"; }; return 0; }
  a="$(act_auditd "$d")"
  if [ -n "$a" ]; then tiene_auditd="si"; agrega auditd "$a" verificable
  else s="$(act_sudo "$d")"; agrega sudo "$s" verificable; fi
  l="$(act_logins "$d")"; agrega logins "$l" verificable
  h="$(act_history "$d")"; agrega bash_history "$h" "no verificable"

  # TSV: fecha-hora, usuario, comando, resumen, fuente, verificable (ordenado por fecha)
  { printf 'fecha-hora\tusuario\tcomando\tresumen\tfuente\tverificable\n'
    sort -t "$(printf '\t')" -k1,1 -s "$w" | awk -F'\t' '
      function pal(c,  a, x) { split(c, a, " "); x=a[1]; if (x=="sudo") x=a[2]; sub(/.*\//, "", x); return x }
      function resumen(c,  x) {
        x=pal(c)
        if (x ~ /^(apt|apt-get|aptitude|dnf|yum|rpm|dpkg|zypper|pacman)$/) return "Instala o actualiza paquetes"
        if (x ~ /^(systemctl|service)$/) return "Gestiona un servicio"
        if (x ~ /^(vim|vi|nano|emacs|nvim)$/) return (c ~ /\/etc\//) ? "Edita un archivo de configuración" : "Edita un archivo"
        if (x ~ /^(rm|rmdir)$/) return "Borra archivos"
        if (x ~ /^(useradd|adduser|usermod|userdel|deluser|groupadd|groupdel|gpasswd)$/) return "Gestiona usuarios o grupos"
        if (x ~ /^(passwd|chpasswd)$/) return "Cambia una contraseña"
        if (x ~ /^(ls|cat|less|more|head|tail|find|stat|tree)$/) return "Lista o lee archivos"
        if (x ~ /^(cp|mv|mkdir|touch)$/) return "Copia, mueve o crea archivos"
        if (x ~ /^(chmod|chown|chgrp)$/) return "Cambia permisos o dueños"
        if (x ~ /^(ssh|scp|sftp|rsync)$/) return "Se conecta o copia hacia otro equipo"
        if (x ~ /^(curl|wget)$/) return "Descarga o consulta por red"
        if (x ~ /^(iptables|nft|ufw|firewall-cmd)$/) return "Cambia o consulta el firewall"
        if (x ~ /^(mysql|mariadb|mysqldump|mysqladmin|psql)$/) return "Usa una base de datos"
        if (x ~ /^(docker|podman)$/) return "Gestiona contenedores"
        if (x ~ /^(reboot|shutdown|poweroff|halt)$/) return "Reinicia o apaga el equipo"
        if (x=="su") return "Cambia de usuario"
        if (x=="login") return "Inicio de sesión"
        return "Comando no reconocido"
      }
      { print $1 "\t" $2 "\t" $3 "\t" resumen($3) "\t" $4 "\t" $5 }'
  } >"$t"

  # Claves: de las filas con fecha y de los comandos sin fecha (se informa sin fecha)
  claves="$({ awk -F'\t' '{print $2 "\t" $1 "\t" $3}' "$w"
              awk -F'\t' '{print $1 "\tsin fecha\t" $2}' "$EVID/.act-sinfecha"; } | act_claves)"
  sf="$(awk -F'\t' '{n[$1]++} END{for (u in n) print u "\t" n[u]}' "$EVID/.act-sinfecha" | sort)"

  {
    printf '# Actividad de los últimos %s días — %s\n\n' "$ACT_DIAS" "${HOST:-host}"
    printf '## Claves encontradas en comandos\n\n'
    if [ -n "$claves" ]; then
      printf 'Clave encontrada en un comando. Verifique si sigue vigente y cámbiela.\n\n'
      printf '%s\n' "$claves" | awk -F'\t' '{print "- " $1 " (" $2 "): `" $3 "`"}'
    else printf 'No se encontraron claves en los comandos leídos.\n'; fi
    printf '\n## Advertencias\n\n'
    printf -- '- Desde: %s. Fuentes con datos:%s.\n' "$d" "${fuentes:- ninguna}"
    if [ -z "$fuentes" ]; then printf -- '- no hay registro de actividad que leer en este host.\n'; fi
    if [ "$tiene_auditd" = no ]; then
      printf -- '- Recomendación: instale y active auditd. Sin él, la actividad de los usuarios no queda registrada de forma verificable.\n'
    fi
    if [ -n "$sf" ]; then
      printf '%s\n' "$sf" | awk -F'\t' '{print "- " $1 ": " $2 " comando(s) en .bash_history sin fecha: no auditable. Active auditd para tener registro con fecha."}'
    fi
    printf -- '- El .bash_history lo puede editar el propio usuario: sus filas van marcadas "no verificable".\n'
    printf -- '- De auditd se leen los registros USER_CMD (comandos ejecutados con sudo).\n\n'
    printf '## Tabla\n\n| fecha-hora | usuario | comando | resumen | fuente | verificable |\n|---|---|---|---|---|---|\n'
    awk -F'\t' 'NR>1 { n=split($3, p, "|"); c=p[1]; for (i=2;i<=n;i++) c=c "\\|" p[i]
                       print "| " $1 " | " $2 " | " c " | " $4 " | " $5 " | " $6 " |" }' "$t"
  } >"$f"
  rm -f "$w" "$EVID/.act-sinfecha"
  ESTADO[8]="ok"
  say "Paso 8 listo → $f  (y $t)"
  if [ -n "$claves" ]; then
    say "ATENCIÓN: clave encontrada en un comando. Verifique si sigue vigente y cámbiela:"
    printf '%s\n' "$claves" | awk -F'\t' '{print "  " $1 " (" $2 "): " $3}'
  fi
}
paso_09_empaquetar() {
  local tgz="$OUT_BASE/auditoria-root-${HOST}-${TS}.tar.gz" i faltan=""
  for i in 1 2 3 4 5 6 7 8; do [ "${ESTADO[$i]:-pendiente}" = ok ] || faltan="$faltan $i"; done
  # MANIFEST: quién, con qué autorización y qué ticket (H6/D4; lo no dado = "no registrada"), hora UTC y sha256
  # de cada archivo de la evidencia (excepto el propio MANIFEST y lo que el tar excluye).
  { printf 'script=%s\nversion=%s\nhost=%s\nfecha=%s\nfecha_iso=%s\n' \
      "$(basename "$0")" "$VERSION" "$HOST" "$TS" "${TS:0:4}-${TS:4:2}-${TS:6:2}T${TS:9:2}:${TS:11:2}:${TS:13:2}Z"
    printf 'usuario_sistema=%s\noperador=%s\nautorizacion=%s\nticket=%s\n' \
      "${SUDO_USER:-$(whoami 2>/dev/null || echo desconocido)}" "${OPERADOR:-no registrada}" \
      "${AUTORIZACION:-no registrada}" "${TICKET:-no registrada}"
    printf 'pasos_sin_ejecutar=%s\n' "${faltan:-ninguno}"
    printf 'sha256_script=%s\n' "$(sha256sum "$0" 2>/dev/null | cut -d' ' -f1)"
    printf 'sha256_archivos:\n'; } >"$EVID/MANIFEST.txt"
  ( cd "$EVID" && find . -type f ! -name MANIFEST.txt ! -path './lynis-run/*' ! -path './.gnupg/*' -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum ) >>"$EVID/MANIFEST.txt"
  [ -n "$faltan" ] && say "AVISO: pasos sin ejecutar en este paquete:$faltan"
  # Se excluye el Lynis extraído (reproducible desde vendor/) y el keyring GPG temporal.
  tar -C "$OUT_BASE" --exclude="$(basename "$EVID")/lynis-run" --exclude="$(basename "$EVID")/.gnupg" \
      -czf "$tgz" "$(basename "$EVID")" || { say "Falló tar"; return 1; }
  chmod 600 "$tgz"   # contiene hashes, usuarios y reglas: solo su dueño
  ( cd "$OUT_BASE" && sha256sum "$(basename "$tgz")" ) | tee "$tgz.sha256"
  ESTADO[9]="ok"
  devolver_dueno
  say "Paquete: $tgz"
  say "Para copiarlo: scp ... (contiene datos sensibles del host)"
}

NOMBRES=(
  "" "Preflight (identidad, distro, FreeIPA, Zabbix/GLPI agent, listeners)"
  "Acceso a root (prioridad)" "SSH hardening" "sudo / PAM / su"
  "Firewall" "Fail2ban" "Lynis" "Actividad de los últimos 30 días" "Empaquetar resultado (.tar.gz + SHA256)"
)
FUNCS=( "" paso_01_preflight paso_02_root paso_03_ssh paso_04_sudo paso_05_firewall paso_06_fail2ban paso_07_lynis paso_08_actividad paso_09_empaquetar )

# ejecutar_paso N: anuncia el inicio (con hora), avisa cada 15 s en los pasos lentos (7 y 8)
# y al terminar informa la duración. La salida de los comandos sigue yendo a la evidencia.
HB_PID=""
trap '[ -n "$HB_PID" ] && kill "$HB_PID" 2>/dev/null; devolver_dueno' EXIT
ejecutar_paso() {
  local n="$1" t0=$SECONDS
  printf '\n[%s/9] %s ... iniciando (%s)\n' "$n" "${NOMBRES[$n]}" "$(date +%H:%M:%S)"
  case "$n" in
    7|8) ( while sleep 15; do printf '      ... sigue trabajando (%ss)\n' "$((SECONDS - t0))"; done ) &
         HB_PID=$! ;;
  esac
  "${FUNCS[$n]}"
  if [ -n "$HB_PID" ]; then kill "$HB_PID" 2>/dev/null; wait "$HB_PID" 2>/dev/null; HB_PID=""; fi
  printf '[%s/9] terminado en %ss (%s)\n' "$n" "$((SECONDS - t0))" "$(date +%H:%M:%S)"
}

menu() {
  local op i
  while true; do
    say ""; say "== Auditoría ${HOST} · v${VERSION} · evidencia: $EVID =="
    for i in 1 2 3 4 5 6 7 8 9; do
      printf ' %s) %-52s [%s]\n' "$i" "${NOMBRES[$i]}" "${ESTADO[$i]:-pendiente}"
    done
    say " a) Ejecutar todos en orden   q) Salir"
    read -r -p "Opción: " op || break
    case "$op" in
      [1-9]) ejecutar_paso "$op" ;;
      a) for i in 1 2 3 4 5 6 7 8 9; do ejecutar_paso "$i"; done ;;
      q) break ;;
      *) say "Opción inválida" ;;
    esac
  done
}

if [ "$RUN_ALL" -eq 1 ]; then
  for i in 1 2 3 4 5 6 7 8 9; do ejecutar_paso "$i"; done
else
  menu
fi
