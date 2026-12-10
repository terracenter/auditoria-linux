#!/usr/bin/env bash
# test-plantilla.sh — el repo cumple el estándar de plantilla-proyecto-dev (repo público).
# (1) archivos obligatorios; (2) badges bajo el título; (3) diagrama .html + .svg válido y enlazado;
# (4) archivos internos ignorados y no versionados; (5) enlaces relativos de los README válidos;
# (6) CHANGELOG con [Unreleased] y cambios nuevos.
# Variable AQUI_REPO: raíz alterna del repo (se usa para pruebas de mutación en copias).
# Uso: ./tests/test-plantilla.sh
set -u
AQUI="${AQUI_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
FAIL=0; N=0
ok()  { N=$((N+1)); printf 'PASS  %s\n' "$1"; }
bad() { N=$((N+1)); FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }

# --- 1. archivos obligatorios ---
for f in README.md README.en.md SECURITY.md CONTRIBUTING.md CHANGELOG.md VERSION ROADMAP.md \
         .github/pull_request_template.md docs/github-repository-standard.md \
         docs/politica-aprobacion-pr.md docs/politica-branch-protection.md; do
  if [ -s "$AQUI/$f" ]; then ok "existe y no está vacío: $f"; else bad "falta o vacío: $f"; fi
done
L="$(wc -l <"$AQUI/LICENSE" 2>/dev/null || echo 0)"
if [ "$L" -ge 15 ]; then ok "LICENSE tiene $L líneas (>=15)"; else bad "LICENSE ausente o corta ($L líneas)"; fi
NI="$(find "$AQUI/.github/ISSUE_TEMPLATE" -maxdepth 1 -type f -name '*.md' 2>/dev/null | wc -l)"
if [ "$NI" -eq 4 ]; then ok "4 ISSUE_TEMPLATE"; else bad "ISSUE_TEMPLATE: $NI (esperado 4)"; fi

# --- 2. badges bajo el título ---
chk_badges() { # archivo, etiqueta licencia, etiqueta estado
  local f="$1" a="$2" b="$3" t l1 l2 l3
  t="$(grep -n '^# ' "$AQUI/$f" 2>/dev/null | head -1 | cut -d: -f1)"
  if [ -z "$t" ]; then bad "$f sin título principal"; return; fi
  l1="$(sed -n "$((t+2))p" "$AQUI/$f")"; l2="$(sed -n "$((t+3))p" "$AQUI/$f")"; l3="$(sed -n "$((t+4))p" "$AQUI/$f")"
  if printf '%s' "$l1" | grep -q "^!\[$a\](https://img.shields.io/" \
     && printf '%s' "$l2" | grep -q "^!\[$b\](https://img.shields.io/" \
     && printf '%s' "$l3" | grep -q '^!\[Stack\](https://img.shields.io/'; then
    ok "$f: badges $a/$b/Stack justo bajo el título"; else bad "$f: badges $a/$b/Stack ausentes o fuera de lugar"; fi
}
chk_badges README.md Licencia Estado
chk_badges README.en.md License Status

# --- 3. diagrama ---
HT="$(find "$AQUI/docs" -maxdepth 1 -name '*.html' 2>/dev/null | head -1)"
SV="$(find "$AQUI/docs" -maxdepth 1 -name '*.svg' 2>/dev/null | head -1)"
if [ -n "$HT" ] && [ -s "$HT" ]; then ok "docs/ tiene diagrama .html ($(basename "$HT"))"; else bad "docs/ sin diagrama .html"; fi
if [ -n "$SV" ] && [ -s "$SV" ]; then ok "docs/ tiene diagrama .svg ($(basename "$SV"))"; else bad "docs/ sin diagrama .svg"; fi
if [ -n "$SV" ] && python3 -I -c 'import sys,xml.dom.minidom as m; d=m.parse(sys.argv[1]); sys.exit(0 if d.documentElement.tagName=="svg" else 1)' "$SV" 2>/dev/null
then ok "el .svg es XML válido con raíz <svg>"; else bad "el .svg no es XML válido"; fi
for r in README.md README.en.md; do
  if [ -n "$SV" ] && grep -qF "(docs/$(basename "$SV"))" "$AQUI/$r" 2>/dev/null; then ok "$r enlaza el .svg"; else bad "$r no enlaza el .svg"; fi
  if [ -n "$HT" ] && grep -qF "(docs/$(basename "$HT"))" "$AQUI/$r" 2>/dev/null; then ok "$r enlaza el .html"; else bad "$r no enlaza el .html"; fi
done

# --- 4. archivos internos ---
for p in /CLAUDE.md /CLAUDE.es-VE.md /TASK_LOG.md /DEVELOPMENT_LOG.md; do
  if grep -qxF "$p" "$AQUI/.gitignore" 2>/dev/null; then ok ".gitignore ignora $p"; else bad ".gitignore no ignora $p"; fi
done
if [ -d "$AQUI/.git" ]; then
  T="$(git -C "$AQUI" ls-files | grep -xE 'CLAUDE\.md|CLAUDE\.es-VE\.md|TASK_LOG\.md|DEVELOPMENT_LOG\.md' || true)"
  if [ -z "$T" ]; then ok "git ls-files no lista archivos internos"; else bad "git versiona archivos internos: $T"; fi
fi
for f in TASK_LOG.md DEVELOPMENT_LOG.md; do
  if [ ! -e "$AQUI/$f" ]; then ok "no existe $f"; else bad "existe $f"; fi
done

# --- 5. enlaces relativos de los README ---
for r in README.md README.en.md; do
  NL=0; BAD=""
  while IFS= read -r u; do
    u="${u%%#*}"; u="${u%%\?*}"
    case "$u" in ''|http*|mailto:*|/*) continue;; esac
    NL=$((NL+1)); [ -e "$AQUI/$u" ] || BAD="$BAD $u"
  done < <(grep -oE '\]\([^)[:space:]]+\)' "$AQUI/$r" | sed -E 's/^\]\(//; s/\)$//')
  if [ -z "$BAD" ] && [ "$NL" -gt 0 ]; then ok "$r: $NL enlaces relativos válidos"; else bad "$r: enlaces rotos o ninguno ($NL):$BAD"; fi
done

# --- 6. CHANGELOG ---
if grep -qxF '## [Unreleased]' "$AQUI/CHANGELOG.md" 2>/dev/null; then ok "CHANGELOG tiene ## [Unreleased]"; else bad "CHANGELOG sin ## [Unreleased]"; fi
U="$(awk '/^## \[Unreleased\]/{f=1;next} /^## \[[0-9]/{n++; if(n==2)exit} f' "$AQUI/CHANGELOG.md" 2>/dev/null)"
for k in 'docs/' 'flujo-auditoria' 'adges'; do
  if printf '%s' "$U" | grep -q "$k"; then ok "Unreleased menciona '$k'"; else bad "Unreleased no menciona '$k'"; fi
done

printf '\n%s pruebas, %s fallos\n' "$N" "$FAIL"
[ "$FAIL" -eq 0 ]
