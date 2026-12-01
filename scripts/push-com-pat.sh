#!/usr/bin/env bash
# Envia os commits locais para o GitHub usando um PAT informado em GH_PAT.
# Uso: GH_PAT=ghp_... scripts/push-com-pat.sh
set -euo pipefail

if [ -z "${GH_PAT:-}" ]; then
    echo "Defina GH_PAT com um PAT valido (ghp_... ou github_pat_...)." >&2
    exit 1
fi

case "$GH_PAT" in
    ghp_*|github_pat_*) ;;
    *) echo "Aviso: o token nao parece um PAT do GitHub (ghp_/github_pat_)." >&2 ;;
esac

ASKPASS="$(mktemp)"
trap 'rm -f "$ASKPASS"' EXIT
cat > "$ASKPASS" <<'INNER'
#!/bin/sh
case "$1" in
    *Username*|*username*) printf '%s\n' 'x-access-token' ;;
    *) printf '%s\n' "$GH_PAT" ;;
esac
INNER
chmod 700 "$ASKPASS"

cd "$(dirname "$0")/.."
export GIT_ASKPASS="$ASKPASS"
export GIT_TERMINAL_PROMPT=0
git push origin main
