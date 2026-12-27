#!/usr/bin/env bash
# Print what you'd look at first when a sync goes wrong.
set -uo pipefail
k() { kubectl --context "${PROFILE:-taskboard}" "$@"; }
k get pods -A -o wide
echo "--- warnings"
k get events -A --field-selector type=Warning --sort-by .lastTimestamp | tail -40
k -n argocd get applications
k -n argocd get applications -o json |
  jq '.items[] | {app: .metadata.name, conditions: .status.conditions, operation: .status.operationState.message, unhealthy: [.status.resources[]? | select(.health.status? and .health.status != "Healthy")]}'
for namespace in $(k get namespaces -o name | sed -n 's#^namespace/\(taskboard-.*\)#\1#p'); do
  echo "--- $namespace"
  k -n "$namespace" get events --sort-by .lastTimestamp | tail -30
  for pod in $(k -n "$namespace" get pods -o name); do
    echo "--- logs $namespace $pod"
    k -n "$namespace" logs "$pod" --all-containers --tail 40
  done
done
