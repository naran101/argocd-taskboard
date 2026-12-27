#!/usr/bin/env bash
# Set which image tag an environment runs. Usage: scripts/set-release.sh ENV TAG
set -euo pipefail
cd "$(dirname "$0")/.."
env=${1:?usage: set-release.sh ENV TAG} tag=${2:?usage: set-release.sh ENV TAG}
[ -d "deploy/overlays/$env" ] || { echo "no such environment: $env" >&2; exit 1; }
[[ $tag =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || { echo "not a valid image tag: $tag" >&2; exit 1; }
cat > "deploy/overlays/$env/release/kustomization.yaml" <<YAML
# What this environment runs. Written by scripts/set-release.sh; promoting copies this file.
apiVersion: kustomize.config.k8s.io/v1alpha1
kind: Component
images:
  - name: ghcr.io/naran101/argocd-taskboard-api
    newTag: $tag
  - name: ghcr.io/naran101/argocd-taskboard-web
    newTag: $tag
YAML
