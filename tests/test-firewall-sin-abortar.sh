#!/usr/bin/env bash
# test-firewall-sin-abortar.sh — el Check #2 de la Fase 0 de auditoria-host-linux.sh es solo
# informativo: detecta el firewall que haya (ufw, firewalld, nftables, iptables/ip6tables), y si no
# hay ninguno lo REPORTA y la auditoría sigue; nunca aborta. Sin root ni red: se extrae el bloque
# del Check #2 y se corre con comandos simulados (funciones), sin tocar el firewall real.
# Uso: ./tests/test-firewall-sin-abortar.sh
set -u
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$AQUI/auditoria-host-linux.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
tiene() { printf '%s' "$1" | awk -v p="$2" 'index($0,p){f=1} END{exit !f}'; }

# Bloque del Check #2 tal como está en el script (hasta el Check #3).
awk '/^# ---- Check #2/{f=1} /^# ---- Check #3/{f=0} f' "$S" >"$T/bloque.sh"
[ -s "$T/bloque.sh" ] && ok "se extrajo el bloque del Check #2" || { bad "no se extrajo el bloque del Check #2"; exit 1; }

# Arnés: chk/err simulados; `command -v` solo ve las funciones definidas por cada escenario.
cat >"$T/base.sh" <<'EOF'
set -u; set -o pipefail
chk() { echo "CHK|$1|$2|$3|$4"; }
err() { :; }
command() {
  if [ "${1:-}" = "-v" ]; then
    case "${2:-}" in
      ufw|nft|iptables|ip6tables|firewall-cmd|systemctl) declare -F "$2" >/dev/null && echo "$2"; return ;;
    esac
  fi
  builtin command "$@"
}
DISTRO_ID=ubuntu; DISTRO_VER=20.04
EOF

# corre <nombre> <definiciones de comandos simulados>  → salida en $OUT, termina en $RC
corre() {
  local n="$1" defs="$2"
  { cat "$T/base.sh"; printf 'CHECKLIST_TXT="%s/%s.txt"; CHECKLIST_RESULT="%s/%s.res"\n' "$T" "$n" "$T" "$n"
    printf '%s\n' "$defs"; cat "$T/bloque.sh"; echo "echo LLEGO"; } >"$T/$n.sh"
  OUT="$(bash "$T/$n.sh" 2>&1)"; RC=$?
}
estado() { printf '%s\n' "$OUT" | awk -F'|' '$1=="CHK" && $2=="C2-FIREWALL"{print $3}'; }
descr()  { printf '%s\n' "$OUT" | awk -F'|' '$1=="CHK" && $2=="C2-FIREWALL"{print $5}'; }

# 1) Sin ningún firewall: NO aborta, reporta como hallazgo y llega al final.
corre sin ""
[ "$RC" -eq 0 ] && tiene "$OUT" 'LLEGO' && ok "sin firewall: no aborta (sigue a la Fase 0 siguiente)" || bad "sin firewall: aborta (rc=$RC)"
[ "$(estado)" = "FAIL" ] && ok "sin firewall: C2 queda FAIL (hallazgo)" || bad "sin firewall: C2 = '$(estado)'"
tiene "$(descr)" 'ninguno' && ok "sin firewall: dice backend ninguno" || bad "sin firewall: no dice backend ninguno"
tiene "$(cat "$T/sin.txt" 2>/dev/null)" 'ubuntu 20.04' && ok "sin firewall: informa el SO detectado" || bad "sin firewall: no informa el SO"

# 2) iptables/ip6tables presentes pero vacíos (solo políticas ACCEPT) NO cuentan como firewall.
corre vacio 'iptables() { printf -- "-P INPUT ACCEPT\n-P FORWARD ACCEPT\n-P OUTPUT ACCEPT\n"; }
ip6tables() { iptables; }'
[ "$RC" -eq 0 ] && [ "$(estado)" = "FAIL" ] && ok "iptables solo con políticas ACCEPT: no es firewall" || bad "iptables vacío tomado como firewall (estado='$(estado)')"

# 3) Cada firewall reconocido deja OK con su backend.
corre ufw 'ufw() { echo "Status: active"; }'
[ "$(estado)" = "OK" ] && tiene "$(descr)" 'ufw' && ok "ufw activo" || bad "ufw activo (estado='$(estado)')"
corre fwd 'firewall-cmd() { echo running; }'
[ "$(estado)" = "OK" ] && tiene "$(descr)" 'firewalld' && ok "firewalld en ejecución" || bad "firewalld en ejecución (estado='$(estado)')"
corre nft 'nft() { printf "table ip filter {\n chain input {\n }\n}\n"; }'
[ "$(estado)" = "OK" ] && tiene "$(descr)" 'nftables' && ok "nftables con solo 'table ip' (no solo inet)" || bad "nftables con solo 'table ip' (estado='$(estado)')"
corre ipt 'iptables() { printf -- "-P INPUT DROP\n-A INPUT -p tcp --dport 22 -j ACCEPT\n"; }'
[ "$(estado)" = "OK" ] && tiene "$(descr)" 'iptables' && ok "iptables con reglas" || bad "iptables con reglas (estado='$(estado)')"
corre ip6 'ip6tables() { printf -- "-P INPUT ACCEPT\n-A INPUT -j DROP\n"; }'
[ "$(estado)" = "OK" ] && tiene "$(descr)" 'iptables' && ok "ip6tables con reglas (solo IPv6)" || bad "ip6tables con reglas (estado='$(estado)')"

# 4) El script ya no contiene el aborto del Check #2.
! awk '/^# ---- Check #2/{f=1} /^# ---- Check #3/{f=0} f' "$S" | grep -q 'exit 3' && ok "el script no tiene exit 3 en el Check #2" || bad "el script aún tiene exit 3 en el Check #2"

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
