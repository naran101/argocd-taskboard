#!/usr/bin/env bash
# Render every manifest and check it against the Kubernetes and custom resource schemas.
set -euo pipefail
cd "$(dirname "$0")/.."
check() {
  docker run --rm -i ghcr.io/yannh/kubeconform:v0.8.0 -strict -summary \
    -kubernetes-version 1.37.0 -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
}
for dir in deploy/overlays/* platform/* labs/scenarios/*; do
  [ -f "$dir/kustomization.yaml" ] || continue
  echo "==> $dir"
  kubectl kustomize "$dir" | check
done
echo "==> argocd"
for file in argocd/root.yaml argocd/apps/*.yaml; do cat "$file"; echo "---"; done | check
