#!/usr/bin/env bash
# ============================================================================
# auditoria-host-linux.sh — Auditoría de Host Linux
# ============================================================================
# Auditoría operativa multidistribución para hosts Linux: postura, red,
# firewall, accesos, logs, paquetes, backups y controles básicos de seguridad.
#
# Fases:
#   0 — Checklist operacional (10 validaciones críticas, aborta si no hay firewall)
#   1 — Inventario y postura general
#   2 — Acceso y autenticación (sshd, sudoers, PAM)
#   3 — Red y firewall (ufw/nft/iptables, sysctl, DNS)
#   4 — Logs, monitoreo y tiempo
#   5 — Actualizaciones y paquetes
#   6 — Backups del host
#   7 — Lynis (herramienta externa)
#
# Uso:
#   sudo ./auditoria-host-linux.sh [OPCIONES]
#
# Opciones:
#   -h, --help                  Muestra esta ayuda.
#   -o, --output-dir <path>     Dir de salida. Si no se pasa, pregunta al usuario.
#                               Si corre con sudo, default es $HOME del usuario
#                               que invoca (no /root).
#   -c, --cliente <name>        Nombre del cliente (metadata, default: propio).
#   -r, --rol <rol>             Rol del host (web, db, mail, etc., default: other).
#   --skip-lynis                No ejecuta Lynis.
#   --no-install                (Sin efecto: el script nunca instala paquetes.)
#   --sin-internet              Asume sin internet; aborta si falta herramienta.
#   --no-tar                    No comprime al final (solo deja la carpeta).
#   --tar                       Comprime al final (default).
#   --keep-tree                 Después de empaquetar, conserva la carpeta cruda.
#                               (default: la carpeta cruda se borra para no dejar basura).
#   --no-cleanup                No avisa de corridas anteriores con permisos root:root (nunca se borran).
#                               (default: las limpia al inicio).
#   --send                      Al final envía el reporte por scp/rsync.
#   --send-method <scp|rsync>   Método de envío (default: scp).
#   --send-target <user@host:/path>  Destino remoto no interactivo.
#                               Si se pasa user@host sin ruta, usa /tmp/<archivo>.
#   --no-send                   No pregunta ni envía reporte al final.
#   -y, --yes                   No pregunta nada interactivo, usa defaults y da por aceptado el aviso de responsabilidad (se muestra igual).
#
# Comportamiento:
#   - Read-only NUNCA modifica el sistema excepto instalar lynis si se puede.
#   - Genera árbol de archivos en el dir de salida (default $HOME del usuario).
#   - Por defecto comprime en .tar.gz al final para SCP/SFTP.
#   - Por defecto BORRA la carpeta cruda después de empaquetar (no deja basura).
#   - Al inicio, limpia corridas anteriores que quedaron con permisos root:root.
# ============================================================================

set -u
set -o pipefail
umask 077   # evidencia y paquete solo legibles por su dueño desde su creación (H8/H9)

# ---------- Defaults ----------
SCRIPT_NAME="auditoria-host-linux.sh"
SCRIPT_VERSION="0.15.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLIENTE="propio"
ROL="other"
HOST_NOMBRE="$(hostname 2>/dev/null || echo unknown)"
FECHA="$(date -u +%Y-%m-%d)"
HORA="$(date -u +%H%M%SZ)"
SKIP_LYNIS=0
NO_INSTALL=0
SIN_INTERNET=0
MAKE_TAR=1
KEEP_TREE=0
ASSUME_YES=0
RECOMENDACION_USO='Recomendación de uso. Entregue el paquete a un analista o a un agente que lea el informe, y que guarde los hallazgos en su base de conocimiento (por ejemplo, un vault de notas con control de versiones). Así queda un historial por host y se puede comparar una auditoría con la siguiente. Recuerde que el paquete contiene información delicada: guárdelo y compártalo solo con quien esté autorizado.'
AVISO_RESPONSABILIDAD='Aviso de responsabilidad. Esta auditoría lee la configuración del host y puede encontrar información delicada: claves en comandos, usuarios, llaves y registros de actividad. Quien ejecuta la auditoría es el único responsable de esa información: de dónde la guarda, a quién se la entrega y qué hace con ella. Ejecútela solo con autorización del dueño del host.'
NO_CLEANUP=0
SEND_REPORT="ask"
SEND_METHOD="scp"
SEND_TARGET=""
OUT_DIR=""

# Detectar el usuario que invocó el script (cuando se corre con sudo).
# Cuando no hay sudo, este script sigue siendo root pero $HOME ya es el correcto.
INVOKER_USER="${SUDO_USER:-${USER}}"
INVOKER_HOME="$(getent passwd "${INVOKER_USER}" 2>/dev/null | cut -d: -f6)"
[ -z "${INVOKER_HOME}" ] && INVOKER_HOME="${HOME}"

# ---------- Colores ----------
if [ -t 1 ]; then
  C_RED='\033[0;31m'
  C_GRN='\033[0;32m'
  C_YEL='\033[0;33m'
  C_BLU='\033[0;34m'
  C_RST='\033[0m'
else
  C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_RST=''
fi

log()    { printf "${C_BLU}[*]${C_RST} %s\n" "$*"; }
ok()     { printf "${C_GRN}[+]${C_RST} %s\n" "$*"; }
warn()   { printf "${C_YEL}[!]${C_RST} %s\n" "$*" >&2; }
err()    { printf "${C_RED}[-]${C_RST} %s\n" "$*" >&2; }
section(){ printf "\n${C_BLU}==== %s ====${C_RST}\n" "$*"; }

# ---------- Entrada interactiva robusta ----------
# Lynis y otros comandos pueden consumir stdin durante una auditoría larga. Abrimos
# el TTY del operador una sola vez al inicio y todos los prompts leen desde este FD.
HAVE_TTY_INPUT=0
if [ -r /dev/tty ]; then
  if { exec 3</dev/tty; } 2>/dev/null; then
    HAVE_TTY_INPUT=1
  fi
fi

prompt_read() {
  local __var="$1"
  local __default="${2:-}"
  if [ "${ASSUME_YES}" -eq 0 ] && [ "${HAVE_TTY_INPUT}" -eq 1 ]; then
    if IFS= read -r "$__var" <&3; then
      return 0
    fi
  fi
  printf -v "$__var" '%s' "$__default"
  return 1
}

report_sent_marker() {
  local report_path="$1"
  if [ -d "${report_path%/}" ]; then
    printf '%s/.reporte-enviado' "${report_path%/}"
  else
    printf '%s.sent' "${report_path%/}"
  fi
}

write_sent_marker() {
  local marker="$1"
  local method="$2"
  local target="$3"
  printf 'sent_at=%s\nmethod=%s\ntarget=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${method}" "${target}" > "${marker}" 2>/dev/null || return 0
  if [ -n "${INVOKER_USER:-}" ] && [ "$EUID" -eq 0 ]; then
    chown "${INVOKER_USER}:${INVOKER_USER}" "${marker}" 2>/dev/null || chown "${INVOKER_USER}" "${marker}" 2>/dev/null || true
  fi
}

normalize_send_target() {
  local target="$1"
  local default_remote_path="$2"
  case "${target}" in
    *@*:*) printf '%s' "${target}" ;;
    *@*) printf '%s:%s' "${target}" "${default_remote_path}" ;;
    *) printf '%s' "${target}" ;;
  esac
}

prompt_send_target() {
  local __var="$1"
  local default_remote_path="$2"
  local value=""
  printf "Destino remoto para el reporte:\n"
  printf "  Enter = usuario@host:%s\n" "${default_remote_path}"
  printf "  También puedes escribir solo usuario@host y se usará %s\n" "${default_remote_path}"
  printf "Destino: "
  prompt_read value "" || true
  value="$(normalize_send_target "${value}" "${default_remote_path}")"
  printf -v "$__var" '%s' "${value}"
}

send_report_file() {
  local report_path="$1"
  local send_target="$2"
  local send_method="$3"
  local report_basename
  local default_remote_path
  local marker
  report_basename="$(basename "${report_path%/}")"
  default_remote_path="/tmp/${report_basename}"

  if [ -z "${send_target}" ] && [ "${HAVE_TTY_INPUT}" -eq 1 ] && [ "${ASSUME_YES}" -eq 0 ]; then
    prompt_send_target send_target "${default_remote_path}"
  fi
  send_target="$(normalize_send_target "${send_target}" "${default_remote_path}")"

  if [ -z "${send_target}" ]; then
    warn "Envío solicitado, pero no se indicó destino remoto. Reporte local: ${report_path}"
    return 1
  fi

  case "${send_method}" in
    scp)
      log "Enviando reporte por scp a ${send_target}"
      if [ -d "${report_path%/}" ]; then
        if scp -pr "${report_path%/}" "${send_target}"; then
          ok "Reporte enviado por scp a ${send_target}"
          marker="$(report_sent_marker "${report_path}")"
          write_sent_marker "${marker}" "scp" "${send_target}"
          return 0
        fi
      elif scp -p "${report_path}" "${send_target}"; then
        ok "Reporte enviado por scp a ${send_target}"
        marker="$(report_sent_marker "${report_path}")"
        write_sent_marker "${marker}" "scp" "${send_target}"
        return 0
      fi
      warn "Falló el envío por scp. Reporte local: ${report_path}"
      return 1
      ;;
    rsync)
      log "Enviando reporte por rsync a ${send_target}"
      if rsync --progress -razu "${report_path}" "${send_target}"; then
        ok "Reporte enviado por rsync a ${send_target}"
        marker="$(report_sent_marker "${report_path}")"
        write_sent_marker "${marker}" "rsync" "${send_target}"
        return 0
      fi
      warn "Falló el envío por rsync. Reporte local: ${report_path}"
      return 1
      ;;
    *)
      warn "Método de envío no soportado: ${send_method}. Usa scp o rsync. Reporte local: ${report_path}"
      return 1
      ;;
  esac
}

# ---------- Help ----------
usage() {
  cat <<EOF
================
${SCRIPT_NAME} — Auditoría de Host Linux
Versión: ${SCRIPT_VERSION}
================
Auditoría operativa multidistribución para hosts Linux: postura, red,
firewall, accesos, logs, paquetes, backups y controles básicos de seguridad.

Fases:
0 — Checklist operacional (10 validaciones críticas, aborta si no hay firewall)
1 — Inventario y postura general
2 — Acceso y autenticación (sshd, sudoers, PAM)
3 — Red y firewall (ufw/nft/iptables, sysctl, DNS)
4 — Logs, monitoreo y tiempo
5 — Actualizaciones y paquetes
6 — Backups del host
7 — Lynis (herramienta externa, si está disponible o se puede instalar)

Uso:
sudo ./auditoria-host-linux.sh [OPCIONES]

Opciones:
-h, --help                         Muestra esta ayuda.
--version                          Muestra la versión del script.
-o, --output-dir <path>            Carpeta de trabajo de ESTA auditoría (no un directorio
                                   padre): debe NO existir o estar vacía. Al final se
                                   empaqueta en <path>.tar.gz y se BORRA (salvo
                                   --keep-tree). Se rechaza \$HOME, /, cualquier
                                   ancestro del HOME y carpetas con contenido.
                                   Sin -o: pregunta; por defecto crea
                                   \$HOME/auditoria-<host>-<fecha>-<hora> del usuario
                                   que invoca (no /root).
-c, --cliente <name>               Nombre del cliente (metadata, default: propio).
-r, --rol <rol>                    Rol del host (web, db, mail, firewall, etc.).
--skip-lynis                       No ejecuta Lynis.
                                   En Linux viejo (Ubuntu <=22) usa vendor/lynis (verificado,
                                   sin red ni instalación).
--no-install                       (Sin efecto: el script nunca instala paquetes.)
--sin-internet                     Asume sin internet; aborta si falta herramienta.
--no-tar                           No comprime al final (solo deja la carpeta).
--tar                              Comprime al final (default).
--keep-tree                        Después de empaquetar, conserva la carpeta cruda.
--no-cleanup                       No avisa de corridas anteriores con permisos root:root (nunca se borran).
--send                             Al final envía el reporte por scp/rsync.
--send-method <scp|rsync>          Método de envío (default: scp).
--send-target <user@host:/path>    Destino remoto no interactivo.
                                   Si se pasa user@host sin ruta, usa /tmp/<archivo>.
--no-send                          No pregunta ni envía reporte al final.
-y, --yes                          No pregunta nada interactivo, usa defaults y da por aceptado el aviso de responsabilidad.
EOF
  exit 0
}

# ---------- Parse args ----------
# Opción con valor sin valor: mensaje legible y salida sin crear nada (H16)
need_val() { [ "$2" -ge 2 ] || { err "La opción $1 requiere un valor."; exit 2; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    --version) printf '%s\n' "${SCRIPT_VERSION}"; exit 0 ;;
    -o|--output-dir) need_val "$1" $#; OUT_DIR="$2"; shift 2 ;;
    -c|--cliente) need_val "$1" $#; CLIENTE="$2"; shift 2 ;;
    -r|--rol) need_val "$1" $#; ROL="$2"; shift 2 ;;
    --skip-lynis) SKIP_LYNIS=1; shift ;;
    --no-install) NO_INSTALL=1; shift ;;
    --sin-internet) SIN_INTERNET=1; NO_INSTALL=1; shift ;;
    --no-tar) MAKE_TAR=0; shift ;;
    --tar) MAKE_TAR=1; shift ;;
    --keep-tree) KEEP_TREE=1; shift ;;
    --no-cleanup) NO_CLEANUP=1; shift ;;
    --send) SEND_REPORT="yes"; shift ;;
    --send-method) need_val "$1" $#; SEND_METHOD="$2"; shift 2 ;;
    --send-target) need_val "$1" $#; SEND_TARGET="$2"; SEND_REPORT="yes"; shift 2 ;;
    --no-send) SEND_REPORT="no"; shift ;;
    -y|--yes) ASSUME_YES=1; shift ;;
    *) err "Opción desconocida: $1"; usage ;;
  esac
done

# ---------- Aviso de responsabilidad ----------
# Con -y se muestra y se da por aceptado; sin -y pide escribir si; sin terminal ni -y, no sigue.
printf '\n%s\n\n' "${AVISO_RESPONSABILIDAD}"
if [ "${ASSUME_YES}" -eq 0 ]; then
  if [ "${HAVE_TTY_INPUT}" -eq 1 ]; then
    printf 'Escriba si para aceptar y continuar: '
    prompt_read REPLY "" || true
    case "${REPLY}" in si|SI|Si|sí|Sí) ;; *) err "No aceptado: la auditoría no se ejecuta."; exit 1 ;; esac
  else
    err "Sin terminal no puedo pedir la aceptación: use -y si acepta el aviso."; exit 1
  fi
fi

# ---------- Registro opcional para el MANIFEST (H6, D4) ----------
# Operador, autorización y ticket son PREGUNTAS del script (no opciones de línea de comandos). Con -y o sin
# terminal no pregunta y registra "no registrada". Con terminal muestra un resumen, pide confirmar y permite
# corregir; lo vacío queda "no registrada".
OPERADOR=""; AUTORIZACION=""; TICKET=""
pedir_registro() {
  local NR='no registrada' o a t r
  if [ "${ASSUME_YES}" -eq 1 ] || [ "${HAVE_TTY_INPUT}" -ne 1 ]; then
    OPERADOR="$NR"; AUTORIZACION="$NR"; TICKET="$NR"; return 0
  fi
  printf '%s\n' "Registro de la auditoría (opcional: Enter deja «$NR»)."
  while true; do
    printf 'Operador (quién ejecuta la auditoría): '; prompt_read o "" || true
    printf 'Autorizado por (quién autorizó la auditoría): ';      prompt_read a "" || true
    printf 'Ticket (número de solicitud): ';          prompt_read t "" || true
    # una sola línea, sin caracteres de control ni espacios en los bordes (no se pueden inyectar líneas al MANIFEST)
    o="$(printf '%s' "$o" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    a="$(printf '%s' "$a" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    t="$(printf '%s' "$t" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    OPERADOR="${o:-$NR}"; AUTORIZACION="${a:-$NR}"; TICKET="${t:-$NR}"
    printf '\n%s\n' "Resumen para revisar:"
    printf '  Operador:     %s\n  Autorizado por: %s\n  Ticket:       %s\n' "$OPERADOR" "$AUTORIZACION" "$TICKET"
    printf '¿Confirma estos datos? (si = continuar, no = corregir): '
    prompt_read r "si" || r="si"
    case "$r" in si|SI|Si|sí|Sí) break ;; esac
  done
}

# ---------- Resolver OUT_DIR si no se pasó por CLI ----------
if [ -z "${OUT_DIR}" ]; then
  DEFAULT_OUT="${INVOKER_HOME}/auditoria-${HOST_NOMBRE}-${FECHA}-${HORA}"
  if [ "${HAVE_TTY_INPUT}" -eq 1 ] && [ "${ASSUME_YES}" -eq 0 ]; then
    printf "Directorio de salida [Enter = %s]: " "${DEFAULT_OUT}"
    prompt_read REPLY "${DEFAULT_OUT}" || true
    [ -z "${REPLY}" ] && REPLY="${DEFAULT_OUT}"
    OUT_DIR="${REPLY}"
  else
    OUT_DIR="${DEFAULT_OUT}"
  fi
fi

# ---------- Guardia de OUT_DIR ----------
# OUT_DIR se empaqueta y luego se borra con rm -rf (salvo --keep-tree): jamás puede ser
# el HOME, un ancestro del HOME, la raíz, una ruta de primer nivel ni una carpeta con datos.
if command -v realpath >/dev/null 2>&1; then
  OUT_DIR="$(realpath -m -- "${OUT_DIR}" 2>/dev/null || printf '%s' "${OUT_DIR}")"
fi
OUT_DIR="${OUT_DIR%/}"
_out_motivo=""
_home_real="${INVOKER_HOME%/}"
command -v realpath >/dev/null 2>&1 && _home_real="$(realpath -m -- "${INVOKER_HOME}" 2>/dev/null || printf '%s' "${INVOKER_HOME%/}")"
if [ -z "${OUT_DIR}" ]; then
  _out_motivo="es la raíz (/)"
elif [ "$(printf '%s' "${OUT_DIR}" | tr -cd '/' | wc -c)" -le 1 ]; then
  _out_motivo="es una ruta de primer nivel del sistema"
elif [ "${OUT_DIR}" = "${_home_real}" ]; then
  _out_motivo="es el HOME de ${INVOKER_USER}"
elif [ -n "${_home_real}" ] && case "${_home_real}/" in "${OUT_DIR}"/*) true ;; *) false ;; esac; then
  _out_motivo="contiene el HOME de ${INVOKER_USER} (${_home_real})"
elif [ -e "${OUT_DIR}" ] && [ ! -d "${OUT_DIR}" ]; then
  _out_motivo="existe y no es una carpeta"
elif [ -d "${OUT_DIR}" ] && [ -n "$(ls -A -- "${OUT_DIR}" 2>/dev/null)" ]; then
  _out_motivo="ya existe y tiene contenido (se borraría al terminar)"
fi
if [ -n "${_out_motivo}" ]; then
  err "-o/--output-dir '${OUT_DIR:-/}' rechazado: ${_out_motivo}."
  err "La carpeta de salida se borra al empaquetar. Usa una ruta nueva, p. ej. ${INVOKER_HOME}/auditoria-${HOST_NOMBRE}-${FECHA}, o quita -o."
  exit 2
fi
OUT_BASE="$(dirname "${OUT_DIR}")"

# ---------- Auditorías previas pendientes de envío ----------
if [ "${NO_CLEANUP}" -eq 0 ] && [ "${SEND_REPORT}" = "ask" ] && [ "${ASSUME_YES}" -eq 0 ] && [ "${HAVE_TTY_INPUT}" -eq 1 ] && [ -d "${OUT_BASE}" ]; then
  PENDING_REPORT="$(find "${OUT_BASE}" -maxdepth 1 -type f -name "auditoria-${HOST_NOMBRE}-*.tar.gz" ! -name "*.sent" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d ' ' -f 2-)"
  if [ -z "${PENDING_REPORT}" ]; then
    PENDING_REPORT="$(find "${OUT_BASE}" -maxdepth 1 -type d -name "auditoria-${HOST_NOMBRE}-*" ! -path "${OUT_DIR}" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d ' ' -f 2-)"
  fi
  if [ -n "${PENDING_REPORT}" ] && [ ! -f "$(report_sent_marker "${PENDING_REPORT}")" ]; then
    warn "Se detectó una auditoría previa sin marca de envío: ${PENDING_REPORT}"
    printf "¿Enviar esa auditoría antes de iniciar una nueva? [s/N]: "
    prompt_read REPLY "n" || true
    case "${REPLY}" in
      s|S|si|SI|sí|SÍ|y|Y|yes|YES) send_report_file "${PENDING_REPORT}" "" "${SEND_METHOD}" || true ;;
      *) warn "No se envió la auditoría previa. Continúa la nueva ejecución." ;;
    esac
  fi
fi

# ---------- Pre-flight ----------
if [ "$EUID" -ne 0 ]; then
  err "Debe ejecutarse como root (sudo)."
  exit 2
fi

# ---------- Aviso (sin borrar) de corridas anteriores con root:root ----------
# Bug histórico (versiones < d99634d): las carpetas quedaban como root:root
# cuando el script corría bajo sudo. Esto bloqueaba al operador para hacer scp
# sin escalar. Al inicio, si hay carpetas de auditorías previas del MISMO host
# con owner root y NO son la corrida actual, solo se avisa: la evidencia previa
# NUNCA se borra (no repudio, hallazgo H2).
if [ "${NO_CLEANUP}" -eq 0 ] && [ -n "${INVOKER_USER}" ] && [ "${INVOKER_USER}" != "root" ]; then
  HOST_PREFIX="${HOST_NOMBRE}"
  HOME_BASE="${INVOKER_HOME}"
  if [ -d "${HOME_BASE}" ]; then
    # Buscar carpetas que coincidan con el patrón auditoria-<HOST>-*,
    # excluyendo la corrida actual, que sean del usuario actual (suyas), o
    # que estén como root:root (basura histórica del bug).
    # H2: la evidencia previa NUNCA se borra (no repudio). Solo se avisa.
    # La corrida actual usa su propia carpeta con timestamp (OUT_DIR).
    found_stale=0
    while IFS= read -r -d '' stale_dir; do
      [ -z "${stale_dir}" ] && continue
      [ "${stale_dir}" = "${OUT_DIR}" ] && continue
      owner="$(stat -c '%U' "${stale_dir}" 2>/dev/null)"
      if [ "${owner}" = "root" ]; then
        warn "Conservando evidencia previa (no se borra): ${stale_dir}"
        found_stale=$((found_stale + 1))
      fi
    done < <(find "${HOME_BASE}" -maxdepth 1 -type d -name "auditoria-${HOST_PREFIX}-*" -print0 2>/dev/null)
    [ "${found_stale}" -gt 0 ] && ok "Evidencia previa conservada (${found_stale} carpeta(s))."
  fi
fi

mkdir -p "${OUT_DIR}"/{logs,postura-general,acceso-autenticacion,red-firewall,logs-monitoreo,actualizaciones,backups,lynis,snapshots-config}
exec 7>&1 8>&2   # originales (fd 3 es el TTY de prompt_read): se restauran al sellar el log (H6)
exec > >(tee -a "${OUT_DIR}/logs/consolidated.log") 2>&1
TEE_PID=$!

log "Inicio: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
log "Host: ${HOST_NOMBRE}"
log "Cliente: ${CLIENTE}"
log "Rol: ${ROL}"
log "Out dir: ${OUT_DIR}"
pedir_registro   # H6/D4: tras el aviso y la limpieza, antes de empezar a auditar

# ---------- Distro detection (robusta) ----------
DISTRO_ID="unknown"
DISTRO_VER="unknown"
DISTRO_FAMILY="unknown"
PKG_MGR="unknown"
LSB_ID=""
LSB_VER=""

if [ -r /etc/os-release ]; then
  # En subshell: os-release define NAME, VERSION, ID... y no debe pisar variables del script (H15)
  DISTRO_ID="$( . /etc/os-release 2>/dev/null; printf '%s' "${ID:-unknown}" )"
  DISTRO_VER="$( . /etc/os-release 2>/dev/null; printf '%s' "${VERSION_ID:-unknown}" )"
fi

# Detección de familia por ID canónico (no por "qué binario existe")
case "${DISTRO_ID}" in
  ubuntu|debian|linuxmint|pop|kali|raspbian|elementary|zorin)
    DISTRO_FAMILY="debian"
    PKG_MGR="apt"
    ;;
  rhel|centos|rocky|almalinux|fedora|ol|amzn)
    DISTRO_FAMILY="rhel"
    PKG_MGR="dnf"
    ;;
  sles|opensuse-tumbleweed|opensuse-leap)
    DISTRO_FAMILY="suse"
    PKG_MGR="zypper"
    ;;
  *)
    # Fallback: detectar por binario si no se pudo por /etc/os-release
    if command -v apt-get >/dev/null 2>&1; then
      DISTRO_FAMILY="debian"
      PKG_MGR="apt"
    elif command -v dnf >/dev/null 2>&1; then
      DISTRO_FAMILY="rhel"
      PKG_MGR="dnf"
    elif command -v yum >/dev/null 2>&1; then
      DISTRO_FAMILY="rhel"
      PKG_MGR="yum"
    elif command -v zypper >/dev/null 2>&1; then
      DISTRO_FAMILY="suse"
      PKG_MGR="zypper"
    fi
    ;;
esac

log "Distro: ${DISTRO_ID} ${DISTRO_VER} (familia: ${DISTRO_FAMILY}, pkg: ${PKG_MGR})"

# ---------- Helper: ejecutar con sudo si no es root ----------
SUDO=""
if [ "$EUID" -ne 0 ]; then
  SUDO="sudo"
fi

# Este script es de SOLO LECTURA: nunca instala ni actualiza paquetes del host
# (decisión D1, 2026-12-05). La única fuente de Lynis que no es del sistema es
# vendor/lynis/, verificada por SHA256 y GPG.

# Lynis del sistema (LYNIS_DIR vacío) o el tarball vendorizado ya verificado y extraído.
LYNIS_DIR=""
LYNIS_ORIGEN="sistema"
lynis_run() {
  if [ -n "${LYNIS_DIR}" ]; then
    ( cd "${LYNIS_DIR}" && ./lynis "$@" )
  else
    lynis "$@"
  fi
}

lynis_version() {
  if [ -n "${LYNIS_DIR}" ] || command -v lynis >/dev/null 2>&1; then
    lynis_run show version 2>/dev/null | head -1 || true
  fi
}

lynis_update_info() {
  if [ -n "${LYNIS_DIR}" ] || command -v lynis >/dev/null 2>&1; then
    lynis_run update info 2>&1 || true
  fi
}

# Distro "vieja": el Lynis de su repositorio queda por detrás del upstream.
# Referencia: Ubuntu 20.04 y 22.04. Los umbrales de las demás familias están por definir.
lynis_distro_antigua() {
  local major="${DISTRO_VER%%.*}"
  case "${major}" in ''|*[!0-9]*) return 1 ;; esac
  case "${DISTRO_ID}" in
    ubuntu)                          [ "${major}" -le 22 ] ;;
    debian)                          [ "${major}" -le 11 ] ;;
    centos|rhel|ol|rocky|almalinux)  [ "${major}" -le 7 ] ;;
    *) return 1 ;;
  esac
}

# Lynis vendorizado (vendor/lynis junto al script). Valores FIJADOS aquí: el archivo
# verificado es exactamente el que se ejecuta. Mismo pin que auditoria-root-acceso.sh.
# No instala nada ni sale a la red. Requiere gpg (la firma es obligatoria).
LY_TGZ="lynis-3.1.7.tar.gz"
LY_SHA="b5314a07fd85fa3ffc7da57b508f0108ec3280d84e4af823f805d95cbbc2428c"
LY_FPR="84FAA9983B24AEF24D6C87F1FEBB7D1812576482"
lynis_preparar_vendorizado() {
  local v="${SCRIPT_DIR}/vendor/lynis" tb gh st d
  tb="${v}/${LY_TGZ}"
  [ -f "${tb}" ] || { warn "Lynis vendorizado ausente: falta ${tb} (copiar vendor/lynis/ junto al script)."; return 1; }
  if [ "$(sha256sum "${tb}" | cut -d' ' -f1)" != "${LY_SHA}" ]; then
    warn "SHA256 de ${LY_TGZ} no coincide con el valor fijado: NO se ejecuta."; return 1
  fi
  if ! command -v gpg >/dev/null 2>&1 || [ ! -f "${tb}.asc" ] || [ ! -f "${v}/cisofy-software.pub" ]; then
    warn "Falta gpg, ${LY_TGZ}.asc o cisofy-software.pub: no se puede verificar la firma, NO se ejecuta."; return 1
  fi
  gh="$(mktemp -d "${TMPDIR:-/tmp}/lynis-gpg.XXXXXX")" || return 1
  chmod 700 "${gh}"
  GNUPGHOME="${gh}" gpg --batch --quiet --import "${v}/cisofy-software.pub" >/dev/null 2>&1
  st="$(GNUPGHOME="${gh}" gpg --batch --status-fd 1 --verify "${tb}.asc" "${tb}" 2>/dev/null)"
  GNUPGHOME="${gh}" gpgconf --kill all >/dev/null 2>&1
  rm -rf -- "${gh}"
  if ! printf '%s\n' "${st}" | grep -qE "^\[GNUPG:\] VALIDSIG .* ${LY_FPR}\$"; then
    warn "Firma GPG inválida o huella distinta de ${LY_FPR}: NO se ejecuta."; return 1
  fi
  d="$(mktemp -d "${TMPDIR:-/tmp}/lynis-vendor.XXXXXX")" || return 1
  if ! tar -xzf "${tb}" -C "${d}" --no-same-owner 2>/dev/null || [ ! -x "${d}/lynis/lynis" ]; then
    warn "No se pudo extraer ${LY_TGZ}."; rm -rf -- "${d}"; return 1
  fi
  chmod -R go-w "${d}"
  # Perfil propio: sin consulta DNS de versión ni pruebas que salen a la red.
  cp "${d}/lynis/default.prf" "${d}/lynis/auditoria.prf" \
    && printf '\nskip-upgrade-test=yes\nskip-test=NETW-2705\nskip-test=PKGS-7383\n' >> "${d}/lynis/auditoria.prf"
  LYNIS_TMP="${d}"
  LYNIS_DIR="${d}/lynis"
  LYNIS_ORIGEN="vendorizado"
  return 0
}
LYNIS_TMP=""

lynis_update_status_from_file() {
  local file="$1"
  awk -F: '/^[[:space:]]*Status[[:space:]]*:/ {gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}' "${file}" 2>/dev/null || true
}

debian_codename() {
  if [ -r /etc/os-release ]; then
    ( . /etc/os-release 2>/dev/null; printf '%s\n' "${VERSION_CODENAME:-}" )
  fi
}

debian_release_state() {
  local major="$1"
  case "${major}" in
    13) echo "stable" ;;
    12) echo "oldstable" ;;
    11) echo "oldoldstable/LTS" ;;
    10|9|8|7|6|5|4|3|2|1) echo "EOL-o-fuera-de-soporte-regular" ;;
    *) echo "desconocido" ;;
  esac
}

write_debian_upgrade_recommendation() {
  [ "${DISTRO_ID}" = "debian" ] || return 0

  local latest_major="13"
  local latest_codename="trixie"
  local installed_major="${DISTRO_VER%%.*}"
  local installed_codename
  local installed_state
  local rec_file="${OUT_DIR}/actualizaciones/debian-release-recomendacion.md"

  installed_codename="$(debian_codename)"
  installed_state="$(debian_release_state "${installed_major}")"

  cat > "${rec_file}" <<EOF
# Recomendación de versión Debian — ${HOST_NOMBRE}

| Campo | Valor |
|---|---|
| Host | ${HOST_NOMBRE} |
| Debian instalado | ${DISTRO_VER} ${installed_codename:-unknown} |
| Estado instalado | ${installed_state} |
| Stable Debian de referencia (mayor) | ${latest_major} ${latest_codename} |
| Fuente (verifique el punto de release vigente) | https://www.debian.org/releases/ |

## Evaluación
EOF

  if [ "${installed_major}" != "${latest_major}" ]; then
    cat >> "${rec_file}" <<EOF

El host no está en la última stable de Debian. Esto puede explicar que paquetes de la distribución, por ejemplo Lynis, estén por detrás del upstream aunque el sistema esté correctamente actualizado dentro de su rama.

## Recomendación principal

Planificar upgrade controlado del sistema operativo a Debian ${latest_major} ${latest_codename}.

## Tarea a crear si no se puede actualizar ahora

- Cliente: ${CLIENTE}
- Host: ${HOST_NOMBRE}
- Tipo: actualización de versión Linux
- Prioridad sugerida: Media/Alta según exposición del host
- Título: Planificar upgrade de ${HOST_NOMBRE} desde Debian ${DISTRO_VER} ${installed_codename:-unknown} a Debian ${latest_major} ${latest_codename}
- Motivo: mantener soporte, paquetes de seguridad y herramientas de auditoría más cercanas a upstream.
- Nota: no hacer upgrade automático desde este script; requiere ventana, backup, snapshot y plan de rollback.
EOF
    warn "Debian ${DISTRO_VER} no es la última stable (${latest_major} ${latest_codename}). Recomendación: ${rec_file}"
  else
    cat >> "${rec_file}" <<EOF

El host está en la última stable conocida por esta regla. No se genera tarea de upgrade de versión Debian por antigüedad de release.
EOF
    ok "Debian está en la última stable conocida (${latest_major} ${latest_codename})."
  fi
}

write_lynis_upstream_recommendation() {
  local rec_file="${OUT_DIR}/lynis/lynis-upstream-recomendacion.md"
  mkdir -p "${OUT_DIR}/lynis"
  cat > "${rec_file}" <<EOF
# Recomendación Lynis upstream — ${HOST_NOMBRE}

## Criterio operativo

La recomendación principal es mantener el sistema operativo en una versión soportada y actualizada. En Debian, la rama stable puede traer una versión de Lynis más vieja que upstream por política de estabilidad.

Si el OS no puede actualizarse todavía, usar https://github.com/CISOfy/lynis puede ser una alternativa temporal para ejecutar una auditoría más reciente, pero no debe reemplazar el upgrade del sistema operativo.

## Validación upstream realizada

- Repositorio: https://github.com/CISOfy/lynis
- El repositorio sigue activo según GitHub API validada el 2026-09-16.
- Última release observada en GitHub API el 2026-09-16: 3.1.7 (2026-06-25).
- El changelog público contiene trabajo posterior hacia 3.1.8 no liberado.
- Las releases de GitHub no publican assets/checksums; no se debe descargar/ejecutar tarball sin verificación de integridad.

## Orden recomendado

1. Preferido: actualizar el host a la última versión stable de la distribución.
2. Si no se puede actualizar el OS: evaluar instalación temporal/controlada de Lynis desde fuente oficial CISOfy/GitHub, documentando commit/tag usado y hash local.
3. No hacer esa instalación automáticamente desde este script sin autorización explícita.
EOF
}

# ---------- Helper: write section ----------
write_phase_header() {
  local phase="$1"; local desc="$2"
  cat > "${OUT_DIR}/${phase}.md" <<EOF
# ${phase} — ${desc}

Generado: $(date -u +%Y-%m-%dT%H:%M:%SZ)
Host: ${HOST_NOMBRE}
Cliente: ${CLIENTE}

EOF
}

write_debian_upgrade_recommendation

# ============================================================================
# FASE 0 — Checklist operacional (10 validaciones críticas)
# ============================================================================
# Esta fase corre ANTES de las 7 fases de auditoría. Reporta si el host
# cumple un estándar mínimo de seguridad
# (Firewall, Whitelist, GeoIP, Fail2ban, SSH Hardening, Anti-Recon,
#  Hardening Root, Verificación Integral)
#
# Política:
#   - Sin firewall (cualquiera)         → FAIL CRITICO (hallazgo P0; la auditoría NO aborta)
#   - Backend iptables-legacy           → WARN urgente (nftables es lo correcto)
#   - BLOQUE 2 anti-recon ausente        → WARN URGENTE
#   - Fail2ban ausente                   → WARN URGENTE
#   - infra-whitelist vacío              → WARN URGENTE
#   - GeoIP allowlist vacío              → WARN URGENTE
#   - Zabbix agent ausente               → WARN URGENTE
#   - Bare metal vs VPS                  → INFO
#   - Registro en inventario             → INFO (placeholder, el operador
#                                                 documenta manualmente)
#   - Docker + iptables-legacy           → INFO (problema conocido)

section "FASE 0 — Checklist operacional (10 validaciones críticas)"
write_phase_header "fase-00-checklist" "Checklist operacional de seguridad"

CHECKLIST_TXT="${OUT_DIR}/fase-00-checklist-operacional.md"
CHECKLIST_RESULT="${OUT_DIR}/fase-00-checklist-resultados.md"

# Inicializar archivo de resultados
# Separador interno: \t (TAB) para evitar ambigüedad con pipes dentro de
# la descripción del hallazgo.
CHECKLIST_SUMMARY="check_id\testado\tcategoria\tdescripcion\n"
declare -A CHECKLIST_STATUS

# Helper para registrar resultado
chk() {
  local id="$1"; local estado="$2"; local cat="$3"; local desc="$4"
  CHECKLIST_STATUS["$id"]="$estado"
  CHECKLIST_SUMMARY+="${id}\t${estado}\t${cat}\t${desc}\n"
}

# Reúne las recomendaciones ANTES de empaquetar (después OUT_DIR ya no existe): fases omitidas,
# checks de la Fase 0 en WARN/FAIL (salvo categoría INFO) y advertencias de Lynis.
RECS=()
recomendaciones_reunir() {
  local l id est cat desc n
  if [ "${SKIP_LYNIS:-0}" -eq 1 ]; then
    RECS+=("Fase 7 omitida por --skip-lynis: no hay evaluación de hardening.")
  elif [ "${LYNIS_OK:-0}" -ne 1 ]; then
    RECS+=("Lynis NO se ejecutó (Fase 7 sin reporte): copiar vendor/lynis/ junto al script con gpg instalado, o instalar lynis con autorización, y repetir.")
  fi
  while IFS=$'\t' read -r id est cat desc; do
    case "${est}" in WARN|FAIL) [ "${cat}" = "INFO" ] || RECS+=("[${id}] ${est} (${cat}): ${desc}") ;; esac
  done < <(printf '%b' "${CHECKLIST_SUMMARY:-}" | tail -n +2)
  if [ -f "${OUT_DIR}/lynis/lynis-report.dat" ]; then
    n="$(grep -c '^warning\[\]=' "${OUT_DIR}/lynis/lynis-report.dat" 2>/dev/null || true)"
    [ "${n:-0}" -gt 0 ] && RECS+=("Lynis reportó ${n} advertencia(s) (warning[]) en lynis-report.dat.")
  fi
  [ -f "${OUT_DIR}/actualizaciones/debian-release-recomendacion.md" ] && RECS+=("Revisión Debian: actualizaciones/debian-release-recomendacion.md")
  [ -f "${OUT_DIR}/lynis/lynis-upstream-recomendacion.md" ] && RECS+=("Revisión Lynis upstream: lynis/lynis-upstream-recomendacion.md")
  return 0
}

# ---- Check #1: Bare metal vs VPS (INFO) ----
# Capturar via archivo temporal para evitar que la asignación se imprima
# al log (exec > >(tee...) redirige TODO).
TMPDIR_CHECK="${OUT_DIR}/logs"
VIRT_FILE="${TMPDIR_CHECK}/virt.detect"
{ systemd-detect-virt 2>/dev/null || echo unknown; } > "${VIRT_FILE}"
VIRT="$(head -1 "${VIRT_FILE}" | tr -d '[:space:]')"
[ -z "${VIRT}" ] && VIRT="unknown"
{
  echo "## Check #1 — Bare metal vs VPS"; echo
  echo "\`\`\`bash"
  echo "\$ systemd-detect-virt"; systemd-detect-virt 2>&1 || true
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
case "${VIRT}" in
  none)
    chk "C1-BAREMETAL" "OK" "INFO" "Host bare-metal (systemd-detect-virt=none)"
    ;;
  kvm|qemu|vmware|xen|microsoft|oracle|amazon)
    chk "C1-BAREMETAL" "WARN" "INFO" "Host es VM (systemd-detect-virt=${VIRT})"
    ;;
  *)
    chk "C1-BAREMETAL" "WARN" "INFO" "Tipo de virtualización desconocido (systemd-detect-virt='${VIRT}')"
    ;;
esac

# ---- Check #2: Firewall (informativo: detecta, reporta y recomienda; NUNCA aborta) ----
# La auditoría reporta el estado del firewall tal cual esté. No detectar uno no prueba que no
# exista, y aunque no exista es un hallazgo del informe, no un motivo para detener la auditoría.
# Se revisan todos los firewalls conocidos (ufw, firewalld, nftables, iptables/ip6tables) para
# informar cuáles hay; FW_BACKEND es el primero que se detecta.
FW_PRESENTE=0
FW_BACKEND="ninguno"
FW_DETECTADOS=""
fw_marca() {
  FW_PRESENTE=1
  FW_DETECTADOS="${FW_DETECTADOS:+${FW_DETECTADOS},}$1"
  [ "${FW_BACKEND}" = "ninguno" ] && FW_BACKEND="$1"
  return 0
}
{
  echo "## Check #2 — Firewall"; echo
  echo "Sistema operativo detectado: ${DISTRO_ID} ${DISTRO_VER}"; echo
  echo "\`\`\`bash"
  if command -v ufw >/dev/null 2>&1; then
    echo "\$ ufw status verbose"; ufw status verbose 2>&1
    ufw status 2>&1 | grep -q "Status: active" && fw_marca "ufw"
  fi
  if command -v firewall-cmd >/dev/null 2>&1; then
    echo "\$ firewall-cmd --state"; firewall-cmd --state 2>&1
    firewall-cmd --state 2>/dev/null | grep -q '^running' && fw_marca "firewalld"
  fi
  if command -v nft >/dev/null 2>&1; then
    echo "\$ nft list ruleset | head -10"; nft list ruleset 2>&1 | head -10
    nft list ruleset 2>/dev/null | grep -q '^table ' && fw_marca "nftables"
  fi
  # iptables/ip6tables: cuenta como firewall si tiene reglas (-A) o una política DROP/REJECT;
  # las políticas ACCEPT por defecto (-P ... ACCEPT) existen siempre y no son un firewall.
  for ipt in iptables ip6tables; do
    command -v "${ipt}" >/dev/null 2>&1 || continue
    echo "\$ ${ipt} -S | head -10"; "${ipt}" -S 2>&1 | head -10
    if "${ipt}" -S 2>/dev/null | grep -qE '^-A|^-P [A-Z]+ (DROP|REJECT)'; then
      case ",${FW_DETECTADOS}," in *,iptables,*) ;; *) fw_marca "iptables" ;; esac
    fi
  done
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${FW_PRESENTE}" -eq 1 ]; then
  chk "C2-FIREWALL" "OK" "CRITICO" "Firewall activo (backend=${FW_BACKEND}; detectados: ${FW_DETECTADOS})"
else
  chk "C2-FIREWALL" "FAIL" "CRITICO" "Sin firewall detectado (backend=ninguno; SO ${DISTRO_ID} ${DISTRO_VER}). Hallazgo P0: instalar y activar un firewall (nftables; ufw en Debian/Ubuntu; firewalld en RHEL/Alma/Rocky). La auditoría continúa"
  warn "Check #2: sin firewall detectado (SO ${DISTRO_ID} ${DISTRO_VER}). Se reporta como hallazgo y la auditoría continúa."
  {
    echo
    echo "> **Hallazgo P0 — sin firewall detectado** (ni ufw, ni firewalld, ni nftables, ni iptables/ip6tables"
    echo "> con reglas o política DROP/REJECT) en \`${DISTRO_ID} ${DISTRO_VER}\`. Es un hallazgo del informe: la auditoría"
    echo "> NO se detuvo. Recomendación: instalar y activar un firewall con whitelist por servicio"
    echo "> (nftables; en Debian/Ubuntu también ufw; en RHEL/Alma/Rocky firewalld) y repetir la auditoría."
  } >> "${CHECKLIST_TXT}"
fi

# ---- Check #3: Backend del firewall (nft vs legacy iptables) ----
FW_NFTABLES=0
lsmod_output="$(lsmod 2>/dev/null | grep -E '^nf_tables|^ip_tables|^iptable_nat|^iptable_filter' || true)"
{
  echo "## Check #3 — Backend del firewall (nftables vs iptables-legacy)"; echo
  echo "\`\`\`bash"
  echo "\$ lsmod | grep -E 'nf_tables|ip_tables|iptable_'"; echo "${lsmod_output}"
  echo "\$ ls -la /sbin/iptables /sbin/ip6tables /sbin/arptables /sbin/ebtables 2>/dev/null"
  ls -la /sbin/iptables /sbin/ip6tables /sbin/arptables /sbin/ebtables 2>/dev/null || true
  echo "\$ update-alternatives --display iptables 2>&1 | head"
  update-alternatives --display iptables 2>&1 | head -10 || true
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if echo "${lsmod_output}" | grep -q "^nf_tables "; then
  FW_NFTABLES=1
fi
if [ "${FW_NFTABLES}" -eq 1 ]; then
  chk "C3-FWBACKEND" "OK" "WARN" "Firewall usa backend nftables (correcto)"
else
  chk "C3-FWBACKEND" "WARN" "WARN" "Firewall parece usar iptables-legacy (no nftables). Migrar a nftables si es posible"
fi

# ---- Check #4: BLOQUE 2 anti-reconocimiento aplicado (URGENTE) ----
# Importante: como el script corre bajo exec > >(tee ...) que redirige TODO
# al log, ANTIRECON_COUNT debe asignarse desde un archivo temporal para que
# el output del grep -c no se imprima DOS veces (una por la asignación y
# otra por el echo posterior).
TMPDIR_CHECK="${OUT_DIR}/logs"
ANTIRECON_FILE="${TMPDIR_CHECK}/antirecon.count"
{ grep -c "ANTIRECON" /etc/ufw/before.rules 2>/dev/null || echo 0; } > "${ANTIRECON_FILE}"
ANTIRECON_COUNT="$(cat "${ANTIRECON_FILE}" | tr -d '[:space:]')"
[ -z "${ANTIRECON_COUNT}" ] && ANTIRECON_COUNT=0
{
  echo "## Check #4 — BLOQUE 2 anti-reconocimiento"; echo
  echo "\`\`\`bash"
  echo "\$ grep -c ANTIRECON /etc/ufw/before.rules"
  echo "${ANTIRECON_COUNT}"
  echo "\$ grep -A1 'ANTIRECON' /etc/ufw/before.rules 2>/dev/null | head -16"
  grep -A1 "ANTIRECON" /etc/ufw/before.rules 2>/dev/null | head -16 || true
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${ANTIRECON_COUNT}" -ge 8 ]; then
  chk "C4-ANTIRECON" "OK" "URGENTE" "BLOQUE 2 anti-recon aplicado (${ANTIRECON_COUNT} reglas)"
else
  chk "C4-ANTIRECON" "WARN" "URGENTE" "BLOQUE 2 anti-recon AUSENTE (${ANTIRECON_COUNT} reglas encontradas, esperado ≥8). Aplicar Manual 01.Firewall.md §BLOQUE 2"
fi

# ---- Check #5: fail2ban instalado (URGENTE) ----
F2B_INSTALLED=0
F2B_ACTIVE=0
if command -v fail2ban-client >/dev/null 2>&1; then
  F2B_INSTALLED=1
  if systemctl is-active fail2ban 2>/dev/null | grep -q active; then
    F2B_ACTIVE=1
  fi
fi
{
  echo "## Check #5 — Fail2ban instalado y activo"; echo
  echo "\`\`\`bash"
  echo "\$ command -v fail2ban-client"
  command -v fail2ban-client 2>&1 || echo "(no instalado)"
  echo "\$ systemctl is-active fail2ban"
  systemctl is-active fail2ban 2>&1 || true
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${F2B_INSTALLED}" -eq 1 ] && [ "${F2B_ACTIVE}" -eq 1 ]; then
  chk "C5-FAIL2BAN" "OK" "URGENTE" "fail2ban instalado y activo"
elif [ "${F2B_INSTALLED}" -eq 1 ]; then
  chk "C5-FAIL2BAN" "WARN" "URGENTE" "fail2ban instalado pero INACTIVO. Activar con 'systemctl enable --now fail2ban'"
else
  chk "C5-FAIL2BAN" "WARN" "URGENTE" "fail2ban NO instalado. Aplicar Manual 04.Fail2ban.md (instalarlo con el gestor de paquetes de la distro)"
fi

# ---- Check #6: Whitelist corporativa infra-whitelist con contenido (URGENTE) ----
INFRA_WL_COUNT=0
INFRA_WL_CONTENT=""
if command -v ipset >/dev/null 2>&1; then
  INFRA_WL_CONTENT="$(ipset list infra-whitelist 2>/dev/null | grep -cE '^[0-9]' || true)"
  INFRA_WL_COUNT="${INFRA_WL_CONTENT}"
fi
{
  echo "## Check #6 — Whitelist corporativa infra-whitelist"; echo
  echo "\`\`\`bash"
  echo "\$ ipset list infra-whitelist 2>&1"
  ipset list infra-whitelist 2>&1 | head -30 || true
  echo "\$ wc -l /etc/ipset/infra-whitelist.txt 2>/dev/null"
  wc -l /etc/ipset/infra-whitelist.txt 2>/dev/null || echo "(no existe SSoT)"
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${INFRA_WL_COUNT}" -ge 1 ]; then
  chk "C6-WHITELIST" "OK" "URGENTE" "infra-whitelist con ${INFRA_WL_COUNT} entradas"
else
  chk "C6-WHITELIST" "WARN" "URGENTE" "infra-whitelist VACÍA o inexistente. Agregar IPs de gestión (Manual 02.infra-whitelist.md)"
fi

# ---- Check #7: GeoIP allowlist con contenido (URGENTE) ----
GEOIP_ALLOW_COUNT=0
GEOIP_BLOCK_COUNT=0
if command -v ipset >/dev/null 2>&1; then
  GEOIP_ALLOW_COUNT="$(ipset list geoip-allow 2>/dev/null | grep -cE '^[0-9]' || true)"
  GEOIP_BLOCK_COUNT="$(ipset list geoip-block 2>/dev/null | grep -cE '^[0-9]' || true)"
fi
{
  echo "## Check #7 — GeoIP allowlist / blocklist"; echo
  echo "\`\`\`bash"
  echo "\$ ipset list geoip-allow 2>&1 | head -20"
  ipset list geoip-allow 2>&1 | head -20 || true
  echo
  echo "\$ ipset list geoip-block 2>&1 | head -20"
  ipset list geoip-block 2>&1 | head -20 || true
  echo "\$ /etc/ipset/geoip-allow.countries 2>/dev/null"
  cat /etc/ipset/geoip-allow.countries 2>/dev/null || echo "(no existe SSoT)"
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${GEOIP_ALLOW_COUNT}" -ge 1 ]; then
  chk "C7-GEOIP" "OK" "URGENTE" "GeoIP allowlist con ${GEOIP_ALLOW_COUNT} entradas (blocklist: ${GEOIP_BLOCK_COUNT})"
else
  chk "C7-GEOIP" "WARN" "URGENTE" "GeoIP allowlist VACÍA. Configurar países permitidos (Manual 03.geoip-ipset.md)"
fi

# ---- Check #8: Zabbix agent (URGENTE si ausente) ----
ZABBIX_OK=0
ZABBIX_ACTIVE=0
if command -v zabbix_agent2 >/dev/null 2>&1 || command -v zabbix_agentd >/dev/null 2>&1; then
  ZABBIX_OK=1
  if systemctl is-active zabbix-agent2 2>/dev/null | grep -q active \
     || systemctl is-active zabbix-agent 2>/dev/null | grep -q active; then
    ZABBIX_ACTIVE=1
  fi
fi
{
  echo "## Check #8 — Zabbix agent"; echo
  echo "\`\`\`bash"
  echo "\$ command -v zabbix_agent2 || command -v zabbix_agentd"
  command -v zabbix_agent2 2>&1 || command -v zabbix_agentd 2>&1 || echo "(no instalado)"
  echo "\$ systemctl is-active zabbix-agent2 || systemctl is-active zabbix-agent"
  systemctl is-active zabbix-agent2 2>&1 || systemctl is-active zabbix-agent 2>&1 || true
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${ZABBIX_OK}" -eq 1 ] && [ "${ZABBIX_ACTIVE}" -eq 1 ]; then
  chk "C8-ZABBIX" "OK" "URGENTE" "Zabbix agent instalado y activo"
elif [ "${ZABBIX_OK}" -eq 1 ]; then
  chk "C8-ZABBIX" "WARN" "URGENTE" "Zabbix agent instalado pero INACTIVO"
else
  chk "C8-ZABBIX" "WARN" "URGENTE" "Zabbix agent NO instalado (se recomienda un agente de monitoreo)"
fi

# ---- Check #9: Registro en GLPI (INFO — placeholder, lo valida el operador) ----
{
  echo "## Check #9 — Registro en el inventario"; echo
  echo
  echo "> **El script NO valida el inventario automáticamente.** El operador debe verificar"
  echo "> manualmente en su sistema de inventario (GLPI u otro) que este host:"
  echo
  echo "> 1. Esté registrado como equipo."
  echo "> 2. Tenga asociado su dueño o cliente."
  echo "> 3. Tenga creado un ticket de auditoría (este informe, una vez aprobado)."
} >> "${CHECKLIST_TXT}"
chk "C9-GLPI" "INFO" "INFO" "Validación manual — el operador verifica el registro en el inventario"

# ---- Check #10: Docker + iptables-legacy (INFO) ----
DOCKER_PRESENTE=0
if command -v docker >/dev/null 2>&1; then
  DOCKER_PRESENTE=1
fi
{
  echo "## Check #10 — Compatibilidad Docker + nftables"; echo
  echo "\`\`\`bash"
  echo "\$ command -v docker"
  command -v docker 2>&1 || echo "(no docker)"
  if [ "${DOCKER_PRESENTE}" -eq 1 ]; then
    echo "\$ docker version --format '{{.Server.Version}}' 2>/dev/null"
    docker version --format '{{.Server.Version}}' 2>/dev/null || echo "(docker no responde)"
    echo "\$ iptables -V"
    iptables -V 2>&1 || true
  fi
  echo "\`\`\`"
} >> "${CHECKLIST_TXT}"
if [ "${DOCKER_PRESENTE}" -eq 1 ] && [ "${FW_NFTABLES}" -eq 1 ]; then
  chk "C10-DOCKER-NFT" "WARN" "INFO" "Docker + nftables detectado. Problema conocido: Docker trabaja con iptables-legacy por defecto. Verificar iptables-nft compatibility. NOTA: pendiente documentar workaround (urgente para IPTV)."
elif [ "${DOCKER_PRESENTE}" -eq 1 ]; then
  chk "C10-DOCKER-NFT" "INFO" "INFO" "Docker detectado, firewall usa iptables-legacy (compatibilidad OK con Docker por ahora)"
else
  chk "C10-DOCKER-NFT" "OK" "INFO" "Sin Docker — no aplica este check"
fi

# ---- Generar tabla de resultados ----
{
  echo "# Resultados del Checklist Operacional (Fase 0)"
  echo
  echo "Generado: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "| Check | Estado | Categoría | Descripción |"
  echo "|---|---|---|---|"
  printf "%b" "${CHECKLIST_SUMMARY}" | \
    awk -F'\t' 'NF >= 4 {printf "| %s | %s | %s | %s |\n", $1, $2, $3, $4}'
} > "${CHECKLIST_RESULT}"

# Mostrar resumen al operador
cat "${CHECKLIST_RESULT}"

# Ningún check aborta la auditoría: los hallazgos (FAIL/WARN) van al informe y a las recomendaciones.
URGENTES=$(printf '%b' "${CHECKLIST_SUMMARY}" | awk -F'\t' '$2=="WARN" && $3=="URGENTE"' | wc -l | tr -d ' ')
if [ "${URGENTES}" -gt 0 ]; then
  warn "Hay ${URGENTES} checks URGENTES pendientes. Ver resultados en fase-00-checklist-resultados.md"
fi

ok "Fase 0 (checklist operacional) completa."

# ============================================================================
# FASE 1 — Inventario y postura general
# ============================================================================
section "FASE 1 — Inventario y postura general"
write_phase_header "fase-01-inventario" "Inventario y postura general"

OUT01="${OUT_DIR}/postura-general"
{
  echo "## Task 1.1 — Identidad y kernel"; echo
  echo '```bash'
  echo "$ hostnamectl"; hostnamectl 2>/dev/null || true
  echo "$ cat /etc/os-release"; cat /etc/os-release
  echo "$ uname -a"; uname -a
  echo "$ uptime"; uptime
  echo "$ who"; who
  echo "$ last -n 20"; last -n 20 2>/dev/null || true
  echo '```'
} > "${OUT01}/identidad-kernel.md"

{
  echo "## Task 1.2 — Hardware, particiones, discos"; echo
  echo '```bash'
  echo "$ lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT"; lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT 2>/dev/null || true
  echo "$ df -hT"; df -hT
  echo "$ cat /etc/fstab"; cat /etc/fstab 2>/dev/null || true
  echo "$ swapon --show"; swapon --show 2>/dev/null || true
  echo "$ free -h"; free -h
  echo "$ nproc"; nproc
  echo "$ lscpu | head -20"; lscpu 2>/dev/null | head -20 || true
  echo "$ dmidecode -s system-manufacturer"; dmidecode -s system-manufacturer 2>/dev/null || true
  echo "$ systemd-detect-virt"; systemd-detect-virt 2>/dev/null || true
  echo '```'
} > "${OUT01}/hardware.md"

{
  echo "## Task 1.3 — Paquetes instalados (resumen)"; echo
  echo '```bash'
  echo "$ dpkg -l | wc -l   # total paquetes"
  dpkg -l 2>/dev/null | wc -l
  echo
  echo "$ Paquetes de seguridad relevantes:"
  case "${PKG_MGR}" in
    apt)
      dpkg -l 2>/dev/null | grep -iE 'openssh|sudo|ufw|nftables|audit|unattended|chrony|ntp|rsyslog|fail2ban|wazuh|zabbix|lynis|apticron|debsums' || echo "(ninguno listado)"
      ;;
    dnf)
      rpm -qa 2>/dev/null | grep -iE 'openssh|sudo|firewalld|nftables|audit|chrony|rsyslog|fail2ban|wazuh|zabbix|lynis' || echo "(ninguno listado)"
      ;;
  esac
  echo '```'
} > "${OUT01}/paquetes.md"

{
  echo "## Task 1.4 — Usuarios y grupos (sin hashes)"; echo
  echo '```bash'
  echo "$ Usuarios con UID >= 1000 y < 65534 (cuenta):"
  getent passwd 2>/dev/null | awk -F: '$3 >= 1000 && $3 < 65534 {print $1}' | wc -l
  echo
  echo "$ Cuentas con password vacío en /etc/shadow (debe ser 0):"
  awk -F: '($2 == "") {print $1}' /etc/shadow 2>/dev/null || echo "(no se pudo leer)"
  echo
  echo "$ root status (login shell):"
  awk -F: '($1 == "root") {print $1": login="$7" shell="$NF}' /etc/passwd
  echo
  echo "$ /home:"
  ls -la /home/ 2>/dev/null || true
  echo
  echo "$ /etc/passwd con login shell válidos (no nologin/false):"
  awk -F: '$7 !~ /(nologin|false|sync|halt|shutdown)$/ && $3 >= 1000 && $3 < 65534 {print $1":"$7}' /etc/passwd 2>/dev/null
  echo '```'
} > "${OUT_DIR}/acceso-autenticacion/usuarios-grupos.md"

# ---------- Task 1.0 baseline comparison ----------
cat > "${OUT_DIR}/postura-general/baseline-comparison.md" <<EOF
## Task 1.0 — Comparación contra el baseline recomendado

| Componente | Esperado | Actual | Estado |
|---|---|---|---|
| fail2ban | instalado, active+enabled | $(command -v fail2ban-client >/dev/null 2>&1 && systemctl is-enabled fail2ban 2>/dev/null || echo no-inst) | $(command -v fail2ban-client >/dev/null 2>&1 && (systemctl is-enabled fail2ban 2>/dev/null | grep -q enabled && echo OK || echo NO) || echo FAIL) |
| unattended-upgrades | instalado, active | $(command -v unattended-upgrade >/dev/null 2>&1 && echo OK || echo NO) | $(command -v unattended-upgrade >/dev/null 2>&1 && (systemctl is-active unattended-upgrades 2>/dev/null | grep -q active && echo OK || echo NO) || echo FAIL) |
| auditd | instalado, active+enabled | $(command -v auditctl >/dev/null 2>&1 && echo OK || echo NO) | $(command -v auditctl >/dev/null 2>&1 && (systemctl is-enabled auditd 2>/dev/null | grep -q enabled && echo OK || echo NO) || echo FAIL) |
| chrony/timesyncd | instalado, active | $(command -v chronyc >/dev/null 2>&1 && echo chrony || (systemctl is-active systemd-timesyncd 2>/dev/null | grep -q active && echo timesyncd || echo NO)) | N/A |
| rsyslog | instalado, active | $(command -v rsyslogd >/dev/null 2>&1 && echo OK || echo NO) | $(command -v rsyslogd >/dev/null 2>&1 && (systemctl is-active rsyslog 2>/dev/null | grep -q active && echo OK || echo NO) || echo FAIL) |
| lynis | instalado (recomendado) | $(command -v lynis >/dev/null 2>&1 && echo OK || echo NO) | N/A |
EOF

ok "Fase 1 completa."

# ============================================================================
# FASE 2 — Acceso y autenticación
# ============================================================================
section "FASE 2 — Acceso y autenticación"
OUT02="${OUT_DIR}/acceso-autenticacion"
SNAP="${OUT_DIR}/snapshots-config"
mkdir -p "${SNAP}"

# Snapshot configs
for src in /etc/ssh/sshd_config /etc/sudoers /etc/security/pwquality.conf; do
  if [ -e "$src" ]; then
    cp -a "$src" "${SNAP}/$(basename "$src").snapshot" 2>/dev/null || true
  fi
done
[ -d /etc/ssh/sshd_config.d ] && cp -ra /etc/ssh/sshd_config.d "${SNAP}/" 2>/dev/null || true
[ -d /etc/sudoers.d ] && cp -ra /etc/sudoers.d "${SNAP}/" 2>/dev/null || true
[ -d /etc/pam.d ] && cp -ra /etc/pam.d "${SNAP}/" 2>/dev/null || true

# SHA256
( cd "${SNAP}" && find . -type f -exec sha256sum {} \; ) > "${OUT_DIR}/logs/snapshots.sha256" 2>/dev/null || true

{
  echo "## Task 2.1 — Snapshot de configs (golden files)"; echo
  echo "Snapshots en: \`${SNAP}\`"
  echo
  echo '```bash'
  echo "$ sha256sum snapshots/ (extracto)"
  cat "${OUT_DIR}/logs/snapshots.sha256" 2>/dev/null | head -30
  echo '```'
} > "${OUT02}/snapshots-configs.md"

{
  echo "## Task 2.2 — sshd effective config"; echo
  echo '```bash'
  echo "$ sudo sshd -T | grep -iE ..."
  sshd -T 2>/dev/null | grep -iE '^(port|addressfamily|listenaddress|permittrootlogin|passwordauthentication|permitemptypasswords|kbdinteractiveauthentication|x11forwarding|clientaliveinterval|clientalivecountmax|logingracetime|allowusers|allowgroups|denyusers|denygroups|maxauthtries|maxsessions|banner|authenticationmethods)' || echo "(sshd no disponible)"
  echo '```'
} > "${OUT02}/sshd-effective.md"

{
  echo "## Task 2.3 — sshd crypto (ciphers/macs/kex/hostkeys)"; echo
  echo '```bash'
  sshd -T 2>/dev/null | grep -iE '^(ciphers|macs|kexalgorithms|hostkeyalgorithms) ' || echo "(no disponible)"
  echo '```'
} > "${OUT02}/sshd-crypto.md"

{
  echo "## Task 2.4 — sudoers"; echo
  echo '```bash'
  echo "$ /etc/sudoers"; cat /etc/sudoers 2>/dev/null | grep -v '^#' | grep -v '^$' || echo "(vacío)"
  echo
  echo "$ ls /etc/sudoers.d/"; ls -la /etc/sudoers.d/ 2>/dev/null
  echo
  echo "$ contenido /etc/sudoers.d/*"
  for f in /etc/sudoers.d/*; do
    [ -e "$f" ] || continue
    echo "--- $f ---"
    cat "$f" 2>/dev/null
    echo
  done
  echo '```'
} > "${OUT02}/sudoers.md"

{
  echo "## Task 2.5 — PAM password policy"; echo
  echo '```bash'
  echo "$ pwquality.conf"; cat /etc/security/pwquality.conf 2>/dev/null | grep -v '^#' | grep -v '^$' || echo "(no existe)"
  echo
  echo "$ pam_pwquality / pam_faillock / pam_unix:"
  grep -rE 'pam_pwquality|pam_faillock|pam_unix' /etc/pam.d/ 2>/dev/null
  echo '```'
} > "${OUT02}/pam-policy.md"

ok "Fase 2 completa."

# ============================================================================
# FASE 3 — Red y firewall
# ============================================================================
section "FASE 3 — Red y firewall"
OUT03="${OUT_DIR}/red-firewall"
FW_SNAP="${OUT_DIR}/snapshots-config/firewall"
mkdir -p "${FW_SNAP}"

# Evidencia completa de firewall/red para poder validar migraciones posteriores
# (nftables, UFW, iptables-nft/legacy, forwarding y puertos) sin volver a
# recolectar estado manualmente antes de cada tarea.
{
  echo "## Task 3.0 — Evidencia completa previa de red/firewall"; echo
  echo "Generado: $(date -u +%Y-%m-%dT%H:%M:%SZ)"; echo
  echo "### Identidad"; echo '```bash'
  echo "$ hostname -f"; hostname -f 2>/dev/null || hostname 2>/dev/null || true
  echo "$ date -Is"; date -Is 2>/dev/null || date
  echo '```'; echo

  echo "### Interfaces"; echo '```bash'
  echo "$ ip -br addr"; ip -br addr 2>&1 || true
  echo '```'; echo

  echo "### Rutas"; echo '```bash'
  echo "$ ip route"; ip route 2>&1 || true
  echo '```'; echo

  echo "### Forwarding IPv4"; echo '```bash'
  echo "$ cat /proc/sys/net/ipv4/ip_forward"; cat /proc/sys/net/ipv4/ip_forward 2>&1 || true
  echo "$ sysctl net.ipv4.ip_forward"; { command -v sysctl >/dev/null 2>&1 && sysctl net.ipv4.ip_forward; } 2>&1 || \
    { [ -x /sbin/sysctl ] && /sbin/sysctl net.ipv4.ip_forward; } 2>&1 || \
    { [ -x /usr/sbin/sysctl ] && /usr/sbin/sysctl net.ipv4.ip_forward; } 2>&1 || true
  echo '```'; echo

  echo "### Servicios firewall"; echo '```bash'
  for svc in nftables ufw fail2ban; do
    echo "$ systemctl is-active ${svc}"; systemctl is-active "${svc}" 2>&1 || true
    echo "$ systemctl is-enabled ${svc}"; systemctl is-enabled "${svc}" 2>&1 || true
    echo
  done
  echo '```'; echo

  echo "### Puertos escuchando"; echo '```bash'
  echo "$ ss -tulpen"; ss -tulpen 2>&1 || true
  echo '```'
} > "${OUT03}/00.evidencia-previa-red-firewall.md"

{
  echo "## Task 3.0.1 — Backups de reglas firewall dentro del reporte"; echo
  echo "Directorio: \`${FW_SNAP}\`"; echo
  echo '```bash'
  if command -v nft >/dev/null 2>&1; then
    nft list ruleset > "${FW_SNAP}/nft-ruleset.before.nft" 2>"${FW_SNAP}/nft-ruleset.before.err" || true
    echo "$ nft list ruleset > ${FW_SNAP}/nft-ruleset.before.nft"
  else
    echo "nft no instalado"
  fi
  if command -v iptables-save >/dev/null 2>&1; then
    iptables-save > "${FW_SNAP}/iptables-save.before.rules" 2>"${FW_SNAP}/iptables-save.before.err" || true
    echo "$ iptables-save > ${FW_SNAP}/iptables-save.before.rules"
  else
    echo "iptables-save no instalado"
  fi
  if command -v ip6tables-save >/dev/null 2>&1; then
    ip6tables-save > "${FW_SNAP}/ip6tables-save.before.rules" 2>"${FW_SNAP}/ip6tables-save.before.err" || true
    echo "$ ip6tables-save > ${FW_SNAP}/ip6tables-save.before.rules"
  else
    echo "ip6tables-save no instalado"
  fi
  if command -v ufw >/dev/null 2>&1; then
    ufw status verbose > "${FW_SNAP}/ufw-status.before.txt" 2>"${FW_SNAP}/ufw-status.before.err" || true
    ufw status numbered > "${FW_SNAP}/ufw-status-numbered.before.txt" 2>>"${FW_SNAP}/ufw-status.before.err" || true
    echo "$ ufw status verbose > ${FW_SNAP}/ufw-status.before.txt"
    echo "$ ufw status numbered > ${FW_SNAP}/ufw-status-numbered.before.txt"
  else
    echo "ufw no instalado"
  fi
  ls -lh "${FW_SNAP}" 2>&1 || true
  echo '```'
} > "${OUT03}/01.backup-reglas-firewall.md"

{
  echo "## Task 3.1 — Listeners (excluyendo Docker)"; echo
  echo '```bash'
  echo "$ ss -tlnp"; ss -tlnp 2>/dev/null | grep -v 'docker\|containerd' || ss -tlnp
  echo
  echo "$ ss -ulnp"; ss -ulnp 2>/dev/null | grep -v 'docker\|containerd' || ss -ulnp
  echo '```'
} > "${OUT03}/listeners.md"

{
  echo "## Task 3.2 — Firewall activo"; echo
  echo '```bash'
  echo "$ ufw status verbose"; ufw status verbose 2>&1
  echo
  echo "$ ufw status numbered"; ufw status numbered 2>&1
  echo
  echo "$ iptables -S"; iptables -S 2>&1 | tee "${FW_SNAP}/iptables-S.before.txt" | head -80
  echo
  echo "$ iptables -L -n"; iptables -L -n 2>&1 | tee "${FW_SNAP}/iptables-L-n.before.txt" | head -80
  echo
  echo "$ nft list ruleset (completo guardado en snapshots-config/firewall/nft-ruleset.before.nft; extracto abajo)"; nft list ruleset 2>&1 | head -80
  echo '```'
} > "${OUT03}/firewall.md"

{
  echo "## Task 3.3 — Sysctl de red (CIS 3.x)"; echo
  echo '```bash'
  sysctl -a 2>/dev/null | grep -E '^(net.ipv4.ip_forward|net.ipv4.conf.all.rp_filter|net.ipv4.conf.all.accept_source_route|net.ipv4.conf.all.accept_redirects|net.ipv4.conf.all.secure_redirects|net.ipv4.conf.all.send_redirects|net.ipv4.conf.all.log_martians|net.ipv4.icmp_echo_ignore_broadcasts|net.ipv4.icmp_ignore_bogus_error_responses|net.ipv4.tcp_syncookies|net.ipv6.conf.all.accept_source_route|net.ipv6.conf.all.accept_redirects|net.ipv6.conf.all.accept_ra)'
  echo '```'
} > "${OUT03}/sysctl-red.md"

{
  echo "## Task 3.4 — DNS resolver"; echo
  echo '```bash'
  echo "$ /etc/resolv.conf (con meta)"; ls -la /etc/resolv.conf; cat /etc/resolv.conf 2>/dev/null
  echo
  echo "$ systemd-resolved status"; systemctl is-active systemd-resolved 2>&1 || true
  if systemctl is-active systemd-resolved >/dev/null 2>&1; then
    echo "$ resolvectl status"; resolvectl status 2>&1 | head -40 || true
  fi
  echo '```'
} > "${OUT03}/dns.md"

{
  echo "## Task 3.b — Netplan / interfaces"; echo
  echo '```bash'
  if [ -d /etc/netplan ]; then
    ls -la /etc/netplan/
    for f in /etc/netplan/*.yaml /etc/netplan/*.yml; do
      [ -e "$f" ] || continue
      echo "--- $f ---"
      cat "$f"
      echo
    done
  fi
  echo
  echo "$ ip addr"; ip addr 2>/dev/null
  echo
  echo "$ ip route"; ip route 2>/dev/null
  echo '```'
} > "${OUT03}/netplan.md"

ok "Fase 3 completa."

# ============================================================================
# FASE 4 — Logs, monitoreo y tiempo
# ============================================================================
section "FASE 4 — Logs, monitoreo y tiempo"
OUT04="${OUT_DIR}/logs-monitoreo"

{
  echo "## Task 4.1 — journald / rsyslog"; echo
  echo '```bash'
  echo "$ rsyslog:"; systemctl is-active rsyslog 2>&1
  echo "$ journald:"; systemctl is-active systemd-journald 2>&1
  echo
  echo "$ rsyslog.conf (no-comentado):"; cat /etc/rsyslog.conf 2>/dev/null | grep -v '^#' | grep -v '^$' | head -30
  echo
  echo "$ /var/log:"; ls -la /var/log/ 2>/dev/null
  echo
  echo "$ journald disk-usage"; journalctl --disk-usage 2>&1 || true
  echo
  echo "$ journald.conf"; cat /etc/systemd/journald.conf 2>/dev/null | grep -v '^#' | grep -v '^$' | head -20
  echo '```'
} > "${OUT04}/journald-rsyslog.md"

{
  echo "## Task 4.2 — auditd (CIS 4.1.x)"; echo
  echo '```bash'
  echo "$ systemctl status auditd:"; systemctl is-active auditd 2>&1
  echo
  echo "$ /etc/audit/auditd.conf:"
  cat /etc/audit/auditd.conf 2>/dev/null | grep -v '^#' | grep -v '^$' | head -20
  echo
  echo "$ /etc/audit/rules.d/*.rules:"
  for f in /etc/audit/rules.d/*.rules; do
    [ -e "$f" ] || continue
    echo "--- $f ---"
    cat "$f" 2>/dev/null
    echo
  done
  echo
  echo "$ auditctl -l (live rules):"
  auditctl -l 2>&1 | head -50
  echo '```'
} > "${OUT04}/auditd.md"

{
  echo "## Task 4.3 — NTP / chrony (CIS 2.x)"; echo
  echo '```bash'
  echo "$ chrony:"; systemctl is-active chrony 2>&1 || true
  echo "$ systemd-timesyncd:"; systemctl is-active systemd-timesyncd 2>&1 || true
  echo
  if [ -e /etc/chrony/chrony.conf ]; then
    echo "$ chrony.conf:"; cat /etc/chrony/chrony.conf 2>/dev/null | grep -v '^#' | grep -v '^$' | head -20
  fi
  echo
  echo "$ timedatectl status:"; timedatectl status 2>&1
  echo '```'
} > "${OUT04}/ntp.md"

{
  echo "## Task 4.4 — Monitoreo (Zabbix / Wazuh)"; echo
  echo '```bash'
  echo "$ zabbix-agent2:"; systemctl is-active zabbix-agent2 2>&1 || true
  echo "$ wazuh-agentd:"; systemctl is-active wazuh-agentd 2>&1 || true
  echo
  echo "$ /etc/zabbix/zabbix_agent2.d/"; ls -la /etc/zabbix/zabbix_agent2.d/ 2>&1
  echo
  echo "$ /var/ossec/etc/ossec.conf (head):"; head -30 /var/ossec/etc/ossec.conf 2>/dev/null || echo "(no presente)"
  echo '```'
} > "${OUT04}/monitoreo.md"

ok "Fase 4 completa."

# ============================================================================
# FASE 5 — Actualizaciones y paquetes
# ============================================================================
section "FASE 5 — Actualizaciones y paquetes"
OUT05="${OUT_DIR}/actualizaciones"

{
  echo "## Task 5.1 — unattended-upgrades / dnf-automatic"; echo
  echo '```bash'
  case "${PKG_MGR}" in
    apt)
      echo "$ systemctl is-active unattended-upgrades:"; systemctl is-active unattended-upgrades 2>&1
      echo
      echo "$ /etc/apt/apt.conf.d/20auto-upgrades:"; cat /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null
      echo
      echo "$ /etc/apt/apt.conf.d/50unattended-upgrades (no-comentado):"
      cat /etc/apt/apt.conf.d/50unattended-upgrades 2>/dev/null | grep -v '^//' | grep -v '^$' | head -30
      ;;
    dnf)
      echo "$ systemctl is-active dnf-automatic.timer:"; systemctl is-active dnf-automatic.timer 2>&1
      echo
      echo "$ /etc/dnf/automatic.conf:"; cat /etc/dnf/automatic.conf 2>/dev/null | head -30
      ;;
  esac
  echo '```'
} > "${OUT05}/auto-upgrades.md"

{
  echo "## Task 5.2 — Paquetes pendientes y CVEs"; echo
  echo '```bash'
  case "${PKG_MGR}" in
    apt) apt list --upgradable 2>/dev/null | head -50 ;;
    dnf) if [ "${SIN_INTERNET}" -eq 1 ]; then echo "(omitido: --sin-internet)"; else dnf check-update -q 2>&1 | head -40; fi ;;
  esac
  echo '```'
} > "${OUT05}/paquetes-pendientes.md"

ok "Fase 5 completa."

# ============================================================================
# FASE 6 — Backups del host
# ============================================================================
section "FASE 6 — Backups del host"
OUT06="${OUT_DIR}/backups"

{
  echo "## Task 6.1 — Inventario de backups"; echo
  echo '```bash'
  echo "$ /etc/crontab"; cat /etc/crontab 2>/dev/null | grep -v '^#' | grep -v '^$' || true
  echo
  for d in /etc/cron.d /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /etc/cron.monthly; do
    echo "$ ls $d"
    ls -la "$d" 2>/dev/null || true
    echo
  done
  echo
  echo "$ crontabs por usuario:"
  for user in $(cut -f1 -d: /etc/passwd); do
    cr=$(crontab -u "$user" -l 2>/dev/null)
    [ -n "$cr" ] && { echo "=== $user ==="; echo "$cr"; echo; }
  done
  echo
  echo "$ systemctl list-timers:"
  systemctl list-timers --all 2>&1 | head -30
  echo '```'
} > "${OUT06}/cron-y-timers.md"

{
  echo "## Task 6.2 — Compliance legal"
  echo
  echo "> [!IMPORTANT] Alcance de esta sección"
  echo "> Este script bash **NO** realiza análisis legal. Solo recolecta"
  echo "> **evidencia** para que el operador la cruce con el marco regulatorio aplicable"
  echo "> al país/jurisdicción donde opera el host y al tipo de data que maneja."
  echo ">"
  echo "> La auditoría bash es **el input**, no el análisis final."
  echo
  echo "### Puntos a revisar (ajustar a la jurisdicción donde opera el host)"
  echo
  echo "- [ ] Política de backup firmada por la gerencia."
  echo "- [ ] Procedimiento de notificación a la autoridad competente."
  echo "- [ ] Retención de logs críticos (definir según tipo de data)."
  echo "- [ ] Cadena de custodia ante incidente."
  echo
  echo "### Otros marcos (referencia)"
  echo
  echo "- **UE / EEE**: GDPR, NIS2, ISO 27001 (si aplica por industria)."
  echo "- **USA**: HIPAA (salud), SOX (financiero), CCPA (privacidad)."
  echo "- **LATAM**: Ley 1581/2012 Colombia, LGPD Brasil, etc."
  echo "- **Sectores regulados** (telecomunicaciones, energía, etc.): reglamentos sectoriales."
  echo
  echo "### Evidencia recolectada por este script (ver otras secciones)"
  echo
  echo "- Logs y monitoreo: \`logs-monitoreo/journald-rsyslog.md\` (Fase 4)"
  echo "- Auditd: \`logs-monitoreo/auditd.md\` (Fase 4)"
  echo "- Configuración de backups: \`backups/cron-y-timers.md\` (Fase 6)"
  echo "- Usuarios y accesos: \`acceso-autenticacion/usuarios-grupos.md\` (Fase 1)"
} > "${OUT06}/compliance-legal.md"

ok "Fase 6 completa."

# ============================================================================
# FASE 7 — Lynis (herramienta de auditoría)
# ============================================================================
section "FASE 7 — Lynis (herramienta de auditoría de seguridad)"

LYNIS_OK=0

if [ "${SKIP_LYNIS}" -eq 1 ]; then
  warn "Saltando Lynis por --skip-lynis."
else
  # Orden de preferencia:
  #  1. Distro vieja (Ubuntu <=22, Debian <=11, RHEL-like <=7) o sin Lynis instalado:
  #     tarball vendorizado, verificado por SHA256 + GPG fijados. No instala nada ni usa red,
  #     así que funciona con --no-install y --sin-internet.
  #  2. Si no hay vendor/ o falla la verificación: Lynis del sistema, o instalarlo (try_install).
  if lynis_distro_antigua || ! command -v lynis >/dev/null 2>&1; then
    if lynis_distro_antigua; then
      log "Distro ${DISTRO_ID} ${DISTRO_VER}: el Lynis del repositorio queda por detrás del upstream. Uso el Lynis vendorizado y verificado."
    else
      log "Lynis no encontrado. Pruebo primero el tarball vendorizado y verificado."
    fi
    if lynis_preparar_vendorizado; then
      ok "Lynis vendorizado ${LY_TGZ}: SHA256 y firma GPG (huella ${LY_FPR}) verificados. No se instaló nada."
    fi
  fi

  if [ -z "${LYNIS_DIR}" ] && ! command -v lynis >/dev/null 2>&1; then
    # La release de GitHub de Lynis NO publica checksums (verificado 2026-08-21 via
    # api.github.com/repos/CISOfy/lynis/releases/latest — assets: []), por eso no se
    # descarga ningún tarball de internet: la única fuente es vendor/lynis/.
    warn "Lynis no disponible: sin vendor/lynis verificado y sin Lynis en el host. Este script no instala paquetes."
    warn "Para resolverse, el operador puede:"
    warn "  1. Copiar vendor/lynis/ junto al script y tener gpg instalado (no requiere red)"
    warn "  2. Deshabilitar Fase 7 con --skip-lynis"
  fi

  if [ -n "${LYNIS_DIR}" ] || command -v lynis >/dev/null 2>&1; then
    OUT07="${OUT_DIR}/lynis"
    mkdir -p "${OUT07}"

    LYNIS_VERSION_BEFORE="$(lynis_version)"
    LYNIS_UPDATE_INFO_BEFORE="${OUT07}/lynis-update-info.before.txt"
    LYNIS_UPDATE_INFO_AFTER="${OUT07}/lynis-update-info.after.txt"
    lynis_update_info > "${LYNIS_UPDATE_INFO_BEFORE}"
    LYNIS_STATUS_BEFORE="$(lynis_update_status_from_file "${LYNIS_UPDATE_INFO_BEFORE}")"

    if [ -n "${LYNIS_STATUS_BEFORE}" ]; then
      log "Lynis (${LYNIS_ORIGEN}): ${LYNIS_VERSION_BEFORE:-versión no detectada}. Estado upstream: ${LYNIS_STATUS_BEFORE}."
    else
      warn "Lynis (${LYNIS_ORIGEN}): ${LYNIS_VERSION_BEFORE:-versión no detectada}. No se pudo determinar el estado upstream; evidencia en ${LYNIS_UPDATE_INFO_BEFORE}."
    fi
    if [ -n "${LYNIS_DIR}" ]; then
      log "Lynis vendorizado: no se consulta al gestor de paquetes."
    else
      log "Lynis del sistema: solo se lee; no se actualiza ni se consulta al gestor de paquetes."
    fi

    LYNIS_VERSION_AFTER="$(lynis_version)"
    lynis_update_info > "${LYNIS_UPDATE_INFO_AFTER}"
    LYNIS_STATUS_AFTER="$(lynis_update_status_from_file "${LYNIS_UPDATE_INFO_AFTER}")"

    if [ "${LYNIS_STATUS_AFTER}" = "Outdated" ]; then
      write_lynis_upstream_recommendation
      warn "Lynis sigue desactualizado según 'lynis update info'. Revisar ${LYNIS_UPDATE_INFO_AFTER}."
      warn "No ejecutes 'lynis update' solo: Lynis exige target. Usa 'lynis update info' o 'lynis update check'."
      warn "Si el paquete de la distro está viejo, se debe instalar/actualizar desde repositorio oficial CISOfy con autorización."
    elif [ -n "${LYNIS_STATUS_AFTER}" ]; then
      ok "Lynis estado upstream: ${LYNIS_STATUS_AFTER}. Versión: ${LYNIS_VERSION_AFTER:-version no detectada}"
    else
      warn "No se pudo determinar estado upstream de Lynis. Revisar ${LYNIS_UPDATE_INFO_AFTER}."
    fi

    {
      echo "lynis_version_before=${LYNIS_VERSION_BEFORE:-unknown}"
      echo "lynis_version_after=${LYNIS_VERSION_AFTER:-unknown}"
      echo "lynis_status_before=${LYNIS_STATUS_BEFORE:-unknown}"
      echo "lynis_status_after=${LYNIS_STATUS_AFTER:-unknown}"
      echo "package_manager=${PKG_MGR}"
      echo "lynis_origen=${LYNIS_ORIGEN}"
      echo "updated_checked_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      echo "update_info_before=${LYNIS_UPDATE_INFO_BEFORE}"
      echo "update_info_after=${LYNIS_UPDATE_INFO_AFTER}"
    } > "${OUT07}/lynis-version.txt"

    log "Ejecutando: lynis audit system --quick --no-colors"
    LYNIS_RAW_STDOUT="${OUT07}/lynis-stdout.raw.txt"
    LYNIS_FILTERED_STDOUT="${OUT07}/lynis-stdout.txt"
    LYNIS_FILTERED_WARNINGS="${OUT07}/lynis-filtered-warnings.txt"

    set +o pipefail
    lynis_run audit system --quick --no-colors ${LYNIS_DIR:+--profile "${LYNIS_DIR}/auditoria.prf"} --logfile "${OUT07}/lynis.log" --report-file "${OUT07}/lynis-report.dat" 2>&1 \
      | tee "${LYNIS_RAW_STDOUT}" \
      | grep -v -F -e "pgrep: pattern that searches for process name longer than 15 characters will result in zero matches" -e "Try \`pgrep -f' option to match against the complete command line." \
      | tee "${LYNIS_FILTERED_STDOUT}"
    LYNIS_RC=${PIPESTATUS[0]}
    set -o pipefail

    grep -F -e "pgrep: pattern that searches for process name longer than 15 characters will result in zero matches" -e "Try \`pgrep -f' option to match against the complete command line." "${LYNIS_RAW_STDOUT}" > "${LYNIS_FILTERED_WARNINGS}" 2>/dev/null || true
    if [ -s "${LYNIS_FILTERED_WARNINGS}" ]; then
      warn "Lynis emitió warnings de pgrep; se guardaron en ${LYNIS_FILTERED_WARNINGS} y no se muestran como ruido operativo."
    fi

    [ "${LYNIS_RC}" -ne 0 ] && warn "Lynis salió con código no-cero (${LYNIS_RC}); revisar ${LYNIS_RAW_STDOUT}."
    [ -f "${OUT07}/lynis-report.dat" ] && {
      ok "Lynis reporte: ${OUT07}/lynis-report.dat"
      HARDENING_SCORE=$(grep -E "^hardening_index|^Hardening index" "${OUT07}/lynis-report.dat" | head -1)
      log "Hardening score: ${HARDENING_SCORE}"
      LYNIS_OK=1
    }
  else
    warn "Lynis no disponible. Continuando sin Fase 7."
  fi
fi

[ -n "${LYNIS_TMP}" ] && rm -rf -- "${LYNIS_TMP}"

recomendaciones_reunir

# Marcar estado Lynis en resumen
echo "Lynis: ${LYNIS_OK}" >> "${OUT_DIR}/logs/lynis.status"

# ============================================================================
# Resumen ejecutivo (auto-generado preliminar)
# ============================================================================
section "Generando resumen ejecutivo preliminar"

_h2b() { command -v "$1" >/dev/null 2>&1 && echo "instalado" || echo "NO instalado"; }
_chrony() { command -v chronyc >/dev/null 2>&1 && echo "chrony-instalado" || (systemctl is-active systemd-timesyncd 2>/dev/null | grep -q active && echo "timesyncd-activo" || echo "NO"); }

# Estado real de una fase: OK solo si su carpeta de evidencia existe y tiene archivos (H10)
fase_estado() { [ -n "$(find "${OUT_DIR}/$1" -type f -print -quit 2>/dev/null)" ] && echo OK || echo FALTA; }

cat > "${OUT_DIR}/RESUMEN-EJECUTIVO.md" <<EOF
# Resumen Ejecutivo Preliminar — Auditoría de Host

> ${AVISO_RESPONSABILIDAD}

| Campo | Valor |
|---|---|
| Host | ${HOST_NOMBRE} |
| Cliente | ${CLIENTE} |
| Rol | ${ROL} |
| Distro | ${DISTRO_ID} ${DISTRO_VER} (familia: ${DISTRO_FAMILY}) |
| Fecha UTC | ${FECHA} ${HORA} |
| Out dir | \`${OUT_DIR}\` |
| Tarball | $([ "${MAKE_TAR}" -eq 1 ] && echo "\`${OUT_DIR}.tar.gz\`" || echo "(no generado, usar --no-tar)") |
| Carpeta cruda | $([ "${KEEP_TREE}" -eq 1 ] && echo "\`${OUT_DIR}/\` (conservada)" || echo "(borrada — solo queda tarball)") |

## Inventario rápido
- fail2ban:           $(_h2b fail2ban-client)
- auditd:             $(_h2b auditctl)
- rsyslog:            $(_h2b rsyslogd)
- chrony/timesyncd:   $(_chrony)
- unattended-upgrades: $(_h2b unattended-upgrade)
- lynis:              $([ "${LYNIS_OK}" -eq 1 ] && echo "INSTALADO+EJECUTADO" || echo "NO EJECUTADO")

## Estado de las fases
| Fase | Archivo | Estado |
|---|---|---|
| 0 — Checklist operacional | \`fase-00-checklist-*.md\` | $([ -s "${OUT_DIR}/fase-00-checklist-resultados.md" ] && echo "OK" || echo "FALTA") |
| 1 — Inventario | \`postura-general/\` | $(fase_estado postura-general) |
| 2 — Acceso/auth | \`acceso-autenticacion/\` | $(fase_estado acceso-autenticacion) |
| 3 — Red/firewall | \`red-firewall/\` + \`snapshots-config/firewall/\` | $(fase_estado red-firewall) — incluye evidencia completa para validar nftables/UFW/iptables, forwarding, rutas, listeners y backups de reglas |
| 4 — Logs/monitoreo | \`logs-monitoreo/\` | $(fase_estado logs-monitoreo) |
| 5 — Updates | \`actualizaciones/\` | $(fase_estado actualizaciones) |
| 6 — Backups | \`backups/\` | $(fase_estado backups) |
| 7 — Lynis | \`lynis/\` | $([ "${LYNIS_OK}" -eq 1 ] && echo "OK" || echo "FALTA (no instalado)") |

## Resumen del Checklist Operacional (Fase 0)
$(cat "${OUT_DIR}/fase-00-checklist-resultados.md" 2>/dev/null || echo "(no generado)")

## Próximos pasos (humano)

1. **Bajar el tarball a su equipo** (rsync/scp):
   \`\`\`
   rsync --progress -razu "${INVOKER_USER}@${HOST_NOMBRE}:~/*.tar.gz" /tmp/
   \`\`\`
2. **Entregarlo** a quien lo va a leer (analista o agente), por un canal seguro: el paquete es delicado.
3. **Comparar contra el benchmark CIS** de la distribución del host.
4. **Armar tabla de hallazgos P0/P1/P2 + cara ejecutiva + cara técnica**.
5. **Cerrar** con el registro de la auditoría y el aviso al responsable del host.

## Recomendación de uso

${RECOMENDACION_USO}
EOF

# ============================================================================
# Empaquetar y finalizar
# ============================================================================
section "Empaquetando"

# ---------- MANIFEST.txt (H6): quién, con qué autorización, qué versión y el sha256 de cada archivo ----------
# Va dentro del paquete. Los hashes cubren todos los archivos de la evidencia excepto el propio MANIFEST.
# Sellado del log: consolidated.log lo escribe un tee asíncrono y el script sigue escribiendo (ownership,
# empaquetado) después. Para que su hash coincida con lo que queda en el tar: se escribe la última línea, se
# restauran stdout/stderr originales (cierra el pipe), se espera a que el tee termine y recién ahí se hashea.
# Lo posterior a este punto sale solo por pantalla y no entra al log.
log "Log sellado: el MANIFEST fija el hash de este archivo; ownership y empaquetado salen solo por pantalla."
exec >&7 2>&8; exec 7>&- 8>&-
LOG_SELLADO=no
for _i in $(seq 1 100); do
  kill -0 "${TEE_PID}" 2>/dev/null || { LOG_SELLADO=si; break; }
  sleep 0.1
done
[ "${LOG_SELLADO}" = si ] || warn "El log no terminó de vaciarse en 10 s: su hash puede no coincidir (queda declarado en el MANIFEST)."
{ printf 'script=%s\nversion=%s\nhost=%s\nfecha=%s\nfecha_iso=%s\n' \
    "$(basename "$0")" "${SCRIPT_VERSION}" "${HOST_NOMBRE}" "${FECHA//-/}T${HORA}" \
    "${FECHA}T${HORA:0:2}:${HORA:2:2}:${HORA:4:2}Z"
  printf 'usuario_sistema=%s\noperador=%s\nautorizacion=%s\nticket=%s\n' \
    "${INVOKER_USER}" "${OPERADOR:-no registrada}" "${AUTORIZACION:-no registrada}" "${TICKET:-no registrada}"
  printf 'sha256_script=%s\n' "$(sha256sum "${SCRIPT_DIR}/$(basename "${BASH_SOURCE[0]}")" 2>/dev/null | cut -d' ' -f1)"
  printf 'log_consolidado_sellado=%s\n' "${LOG_SELLADO}"
  printf 'sha256_archivos:\n'; } >"${OUT_DIR}/MANIFEST.txt"
( cd "${OUT_DIR}" && find . -type f ! -name MANIFEST.txt -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum ) >>"${OUT_DIR}/MANIFEST.txt"

# ---------- Ajuste de permisos al usuario que invocó el script ----------
# Se aplica ANTES del tar para que el tarball contenga los permisos del
# usuario real, no de root. Si el script corrió bajo sudo (INVOKER_USER != root),
# transferimos ownership del directorio y dejaremos el tarball bajo el usuario.
# Casos:
#   - sudo bash script.sh           -> INVOKER_USER = usuario original
#   - sudo -u otro bash script.sh   -> INVOKER_USER = "otro"
#   - bash script.sh (como root)    -> INVOKER_USER = root, no se cambia
if [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ]; then
  log "Ajustando ownership a ${INVOKER_USER}:${INVOKER_USER} para SCP sin escalación."
  if chown -R "${INVOKER_USER}:${INVOKER_USER}" "${OUT_DIR}" 2>/dev/null; then
    ok "Ownership aplicado a ${OUT_DIR}"
  else
    warn "No se pudo aplicar chown a ${OUT_DIR} (¿filesystem readonly?). El reporte queda como root:root."
  fi
fi

TAR_PATH=""
if [ "${MAKE_TAR}" -eq 1 ]; then
  cd "${OUT_BASE}" || { err "No se pudo entrar a ${OUT_BASE}. La evidencia queda en ${OUT_DIR}."; exit 1; }
  # Si tar falla, la carpeta cruda es la única copia de la evidencia: no se borra,
  # no queda un tarball parcial y no se anuncia éxito.
  if ! tar -czf "${OUT_DIR}.tar.gz" "$(basename "${OUT_DIR}")"; then
    rm -f "${OUT_DIR}.tar.gz"
    err "tar falló al empaquetar. La evidencia queda SIN empaquetar en: ${OUT_DIR}"
    exit 1
  fi
  TAR_PATH="${OUT_DIR}.tar.gz"
  TAR_SIZE=$(du -h "${TAR_PATH}" | awk '{print $1}')
  # Ajuste de permisos también al tarball (quedó como root porque tar corrió
  # bajo sudo). Mismo user que OUT_DIR.
  if [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ]; then
    chown "${INVOKER_USER}:${INVOKER_USER}" "${TAR_PATH}" 2>/dev/null || true
  fi
fi

# ---------- Limpieza: borrar carpeta cruda por defecto ----------
# Política: no dejar basura. Solo queda el .tar.gz (o la carpeta si --keep-tree).
if [ "${KEEP_TREE}" -eq 0 ] && [ -n "${TAR_PATH}" ] && [ -d "${OUT_DIR}" ]; then
  log "Borrando carpeta cruda (--keep-tree para conservar)."
  if rm -rf "${OUT_DIR}" 2>/dev/null; then
    ok "Carpeta cruda borrada. Solo queda el tarball."
  else
    warn "No se pudo borrar ${OUT_DIR}. El operador puede hacerlo manualmente."
  fi
fi

ok "Listo."
if [ -n "${TAR_PATH}" ]; then
  ok "📦 Reporte empaquetado en: ${TAR_PATH} (${TAR_SIZE})"
fi
if [ "${KEEP_TREE}" -eq 1 ] && [ -d "${OUT_DIR}" ]; then
  ok "📁 Carpeta cruda (conservada por --keep-tree): ${OUT_DIR}"
fi

section "Recomendaciones / tareas detectadas"
if [ "${#RECS[@]}" -eq 0 ]; then
  ok "Sin recomendaciones automáticas adicionales."
else
  for r in "${RECS[@]}"; do warn "${r}"; done
  echo "Recomendaciones: ${#RECS[@]}"
fi

# ---------- Envío opcional del reporte ----------
REPORT_PATH=""
if [ -n "${TAR_PATH}" ]; then
  REPORT_PATH="${TAR_PATH}"
elif [ -d "${OUT_DIR}" ]; then
  REPORT_PATH="${OUT_DIR}/"
fi

if [ -n "${REPORT_PATH}" ]; then
  if [ "${SEND_REPORT}" = "ask" ]; then
    if [ "${HAVE_TTY_INPUT}" -eq 1 ] && [ "${ASSUME_YES}" -eq 0 ]; then
      printf "¿Enviar reporte ahora por scp/rsync? [s/N]: "
      prompt_read REPLY "n" || true
      case "${REPLY}" in
        s|S|si|SI|sí|SÍ|y|Y|yes|YES) SEND_REPORT="yes" ;;
        *) SEND_REPORT="no" ;;
      esac
    else
      SEND_REPORT="no"
    fi
  fi

  if [ "${SEND_REPORT}" = "yes" ]; then
    send_report_file "${REPORT_PATH}" "${SEND_TARGET}" "${SEND_METHOD}" || true
  fi
fi

section "Recomendación de uso"
echo "${RECOMENDACION_USO}"

exit 0
