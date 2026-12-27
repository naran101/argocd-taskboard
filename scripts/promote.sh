#!/usr/bin/env bash
# Copy what one environment runs to the next. Usage: scripts/promote.sh dev staging
# Only changes the file; commit it on a branch and open a pull request to release it.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-} ${2:-}" in
  "dev staging" | "staging prod") ;;
  *) echo "usage: promote.sh dev staging | promote.sh staging prod" >&2; exit 1 ;;
esac
from=deploy/overlays/$1/release/kustomization.yaml
to=deploy/overlays/$2/release/kustomization.yaml
if cmp -s "$from" "$to"; then echo "$2 already runs the same version as $1"; exit 0; fi
cp "$from" "$to"
echo "$2 will run $(awk '/newTag/ {print $2; exit}' "$to")"
