#!/usr/bin/env bash
# Create the minikube cluster, install Argo CD and hand over to GitOps. Safe to re-run.
#   scripts/bootstrap.sh            everything
#   scripts/bootstrap.sh --no-apps  cluster, Argo CD and secrets only (CI uses this)
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE=${PROFILE:-taskboard}
CPUS=${CPUS:-4}
MEMORY=${MEMORY:-6g} # must be below Docker Desktop's own limit; its 8 GB setting offers about 7.7
KUBERNETES_VERSION=${KUBERNETES_VERSION:-v1.37.0}

for tool in docker minikube kubectl openssl; do
  command -v "$tool" >/dev/null || { echo "Missing: $tool (on a Mac: brew install $tool)" >&2; exit 1; }
done
docker info >/dev/null 2>&1 || { echo "Docker isn't running. Start it and try again." >&2; exit 1; }

# Always name the context, so this can never touch another cluster you're logged in to.
k() { kubectl --context "$PROFILE" "$@"; }

# Reads the value from stdin so it never shows up in the process list. An existing secret is
# kept: Postgres only reads its password on first start, so a new one would lock the app out.
secret() { # namespace name [extra create args]
  local namespace=$1 name=$2
  shift 2
  k create namespace "$namespace" --dry-run=client -o yaml | k apply -f - >/dev/null
  if k -n "$namespace" get secret "$name" >/dev/null 2>&1; then
    echo "secret $namespace/$name: kept"
  else
    openssl rand -hex 24 | tr -d '\n' |
      k -n "$namespace" create secret generic "$name" --from-file=password=/dev/stdin "$@" >/dev/null
    echo "secret $namespace/$name: created"
  fi
}

echo "==> Cluster"
# Calico, because minikube's default network ignores NetworkPolicy.
minikube start --profile "$PROFILE" --keep-context --driver docker --cni calico \
  --cpus "$CPUS" --memory "$MEMORY" --kubernetes-version "$KUBERNETES_VERSION" \
  --addons metrics-server

echo "==> Argo CD"
# Server-side, because one Argo CD resource definition is too big for client-side apply.
k apply --server-side --force-conflicts -k argocd/install >/dev/null
k -n argocd rollout status statefulset/argocd-application-controller --timeout 10m
for deployment in argocd-repo-server argocd-applicationset-controller argocd-redis argocd-server; do
  k -n argocd rollout status "deployment/$deployment" --timeout 10m
done

echo "==> Secrets"
for env in dev staging prod; do secret "taskboard-$env" taskboard-db; done
secret monitoring grafana-admin --from-literal=username=admin

if [ "${1:-}" = "--no-apps" ]; then exit 0; fi

echo "==> Applications"
k apply -f argocd/root.yaml
cat <<'DONE'

Argo CD is now deploying everything from Git. The first run takes several minutes.
  make status           what is synced and healthy
  make argocd           open the Argo CD UI
  make app ENV=dev      open the task manager
DONE
