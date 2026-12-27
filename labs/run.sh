#!/usr/bin/env bash
# Start a broken version of the app in its own namespace, taskboard-lab.
#   labs/run.sh 3            start lab 3
#   labs/run.sh 3 my-fix     start lab 3 from your own pushed branch
#   labs/run.sh reset        clean up
set -euo pipefail
CONTEXT=${PROFILE:-taskboard}
NAMESPACE=taskboard-lab
k() { kubectl --context "$CONTEXT" "$@"; }
reset() {
  # The Application goes first, or it would recreate what we delete.
  k -n argocd delete application "$NAMESPACE" --ignore-not-found --wait >/dev/null
  k delete namespace "$NAMESPACE" --ignore-not-found --wait >/dev/null
}

case "${1:-}" in
  reset) reset; echo "Lab removed"; exit 0 ;;
  [1-9]) lab=0$1 ;;
  *) echo "usage: labs/run.sh 1-9 [branch] | labs/run.sh reset" >&2; exit 1 ;;
esac

reset
k create namespace "$NAMESPACE" >/dev/null
openssl rand -hex 24 | tr -d '\n' |
  k -n "$NAMESPACE" create secret generic taskboard-db --from-file=password=/dev/stdin >/dev/null
k apply -f - >/dev/null <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: $NAMESPACE
  namespace: argocd
spec:
  project: taskboard
  source:
    repoURL: https://github.com/naran101/argocd-taskboard.git
    targetRevision: ${2:-main}
    path: labs/scenarios/$lab
  destination:
    server: https://kubernetes.default.svc
    namespace: $NAMESPACE
  syncPolicy:
    automated: { prune: true, selfHeal: true }
YAML
echo "Lab $1 is starting in namespace $NAMESPACE. Give it two minutes, then open labs/README.md."
