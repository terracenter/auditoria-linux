#!/usr/bin/env bash
# test-version-unica.sh — el archivo VERSION es la única verdad: todo lo que muestra versión coincide.
# (1) auditoria-host-linux.sh --version imprime exactamente VERSION; (2) auditoria-root-acceso.sh
# --version/-V; (3) auditar-host.sh --version/-V, rc 0 sin pedir host; (4) SCRIPT_VERSION, VERSION y
# LANZADOR_VERSION leídas del texto; (5) READMEs, ROADMAP y scripts sin versiones de script distintas
# (v0.3.0, 0.12.x, 2026.12.01-1, cualquier v0.X.Y ajena); (6) VERSION con formato X.Y.Z.
# Variable AQUI_REPO: raíz alterna del repo (se usa para pruebas de mutación en copias).
# No requiere root ni red.
# Uso: ./tests/test-version-unica.sh
set -u
AQUI="${AQUI_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
VER="$(tr -d '[:space:]' <"$AQUI/VERSION" 2>/dev/null)"

# --- 6. formato de VERSION ---
if [ "$(wc -l <"$AQUI/VERSION")" -le 1 ] && printf '%s' "$VER" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
  ok "VERSION tiene formato X.Y.Z ($VER)"; else bad "VERSION no tiene formato X.Y.Z ('$VER')"; fi

# --- 1. auditoria-host-linux.sh ---
O="$(bash "$AQUI/auditoria-host-linux.sh" --version </dev/null 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ "$O" = "$(cat "$AQUI/VERSION")" ]; then ok "auditoria-host-linux.sh --version == VERSION"
else bad "auditoria-host-linux.sh --version='$O' rc=$RC (esperado $VER)"; fi

# --- 2. auditoria-root-acceso.sh ---
for f in --version -V; do
  O="$(env -u SUDO_USER bash "$AQUI/auditoria-root-acceso.sh" $f </dev/null 2>&1)"; RC=$?
  if [ "$RC" -eq 0 ] && [ "$O" = "auditoria-root-acceso.sh $VER" ]; then ok "auditoria-root-acceso.sh $f == '... $VER'"
  else bad "auditoria-root-acceso.sh $f='$O' rc=$RC"; fi
done

# --- 3. auditar-host.sh ---
for f in --version -V; do
  O="$(bash "$AQUI/auditar-host.sh" $f </dev/null 2>&1)"; RC=$?
  if [ "$RC" -eq 0 ] && [ "$O" = "auditar-host.sh $VER" ]; then ok "auditar-host.sh $f == '... $VER' (rc 0, sin pedir host)"
  else bad "auditar-host.sh $f='$O' rc=$RC"; fi
done

# --- 4. variables leídas del texto ---
leer() { sed -nE "s/^$2=\"([^\"]*)\".*/\1/p" "$AQUI/$1" | head -1; }
for par in "auditoria-host-linux.sh:SCRIPT_VERSION" "auditoria-root-acceso.sh:VERSION" "auditar-host.sh:LANZADOR_VERSION"; do
  s="${par%%:*}"; v="${par##*:}"; got="$(leer "$s" "$v")"
  if [ "$got" = "$VER" ]; then ok "$s: $v=$got coincide con VERSION"; else bad "$s: $v='$got' != $VER"; fi
done

# --- 5. sin versiones de script ajenas ---
for pat in 'v0\.3\.0' '0\.12\.[0-9]+' '2026\.12\.01-1'; do
  H="$(grep -nE "$pat" "$AQUI/README.md" "$AQUI/README.en.md" "$AQUI/ROADMAP.md" "$AQUI"/*.sh 2>/dev/null | head -3)"
  if [ -z "$H" ]; then ok "ninguna mención de /$pat/"; else bad "mención prohibida /$pat/: $H"; fi
done
for f in README.md README.en.md install.sh auditar-host.sh auditoria-host-linux.sh auditoria-root-acceso.sh; do
  H="$(grep -noE 'v0\.[0-9]+\.[0-9]+' "$AQUI/$f" | grep -vF "v$VER" | head -3)"
  if [ -z "$H" ]; then ok "$f: todo v0.X.Y es v$VER"; else bad "$f: versión distinta de v$VER: $H"; fi
done
H="$(grep -noE '`[a-z-]+\.sh` +[0-9]+\.[0-9]+\.[0-9]+' "$AQUI/ROADMAP.md" | grep -vF " $VER" | head -3)"
if [ -z "$H" ]; then ok "ROADMAP.md: versiones de script == $VER"; else bad "ROADMAP.md: versión distinta de $VER: $H"; fi

printf '\nPruebas: %s  Fallos: %s\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
