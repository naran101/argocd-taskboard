#!/usr/bin/env bash
# Deploy one commit through Argo CD on a throwaway cluster and prove it behaves.
# Expects scripts/bootstrap.sh --no-apps to have run and the test images to be loaded.
set -euo pipefail
cd "$(dirname "$0")/../.."

: "${REVISION:?set REVISION to the commit Argo CD should deploy}"
CONTEXT=${PROFILE:-taskboard}
APP=taskboard-staging # staging has everything prod has
URL=http://127.0.0.1:18081
k() { kubectl --context "$CONTEXT" "$@"; }
step() { printf '\n==> %s\n' "$*"; }
retry() { # seconds command...
  local deadline=$((SECONDS + $1))
  shift
  until "$@"; do
    [ "$SECONDS" -lt "$deadline" ] || { echo "timed out: $*" >&2; return 1; }
    sleep 3
  done
}
app_is() { [ "$(k -n argocd get application "$APP" -o jsonpath='{.status.sync.status} {.status.health.status} {.status.operationState.phase}')" = "$1" ]; }

step "Argo CD deploys $REVISION"
k apply -f argocd/apps/projects.yaml
k apply -f - <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: $APP
  namespace: argocd
spec:
  project: taskboard
  source:
    repoURL: https://github.com/naran101/argocd-taskboard.git
    targetRevision: $REVISION
    path: deploy/overlays/staging
    kustomize:
      images:
        - ghcr.io/naran101/argocd-taskboard-api:cluster-test
        - ghcr.io/naran101/argocd-taskboard-web:cluster-test
  destination:
    server: https://kubernetes.default.svc
    namespace: $APP
  syncPolicy:
    automated: { prune: true, selfHeal: true }
    syncOptions: [PruneLast=true]
YAML
retry 600 app_is "Synced Healthy Succeeded"
k -n "$APP" get pods,hpa

step "The app works end to end"
k -n "$APP" port-forward svc/taskboard-web 18081:80 >/dev/null 2>&1 &
trap 'kill %1 2>/dev/null || true' EXIT
retry 30 curl -fsS -o /dev/null "$URL/"
curl -fsS "$URL/api/info" | tee /dev/stderr | jq -e '.environment == "staging" and .version == "cluster-test"' >/dev/null
id=$(curl -fsS -H 'Content-Type: application/json' -d '{"title":"survive a restart"}' "$URL/api/tasks" | jq -e .id)
curl -fsS -X PATCH -H 'Content-Type: application/json' -d '{"status":"doing"}' "$URL/api/tasks/$id" | jq -e '.status == "doing"' >/dev/null
[ "$(curl -s -o /dev/null -w '%{http_code}' "$URL/metrics")" = 404 ] || { echo "metrics are exposed" >&2; exit 1; }

step "Data survives losing the database pod"
k -n "$APP" delete pod taskboard-postgres-0
k -n "$APP" rollout status statefulset/taskboard-postgres --timeout 3m
has_task() { curl -fsS "$URL/api/tasks" 2>/dev/null | jq -e --argjson id "$id" 'any(.[]; .id == $id)' >/dev/null; }
retry 90 has_task

step "Network policies are enforced"
from_web() { k -n "$APP" exec deploy/taskboard-web -- "$@"; }
from_web nc -z -w 5 taskboard-api 8000 # the same check must succeed where traffic is allowed
if from_web nc -z -w 5 taskboard-postgres 5432; then echo "web can reach the database" >&2; exit 1; fi

step "Argo CD repairs drift"
old=$(k -n "$APP" get deployment taskboard-web -o jsonpath='{.metadata.uid}')
k -n "$APP" delete deployment taskboard-web
recreated() { local uid; uid=$(k -n "$APP" get deployment taskboard-web -o jsonpath='{.metadata.uid}' 2>/dev/null) && [ "$uid" != "$old" ]; }
retry 180 recreated
retry 180 app_is "Synced Healthy Succeeded"

echo
echo "All cluster checks passed"
