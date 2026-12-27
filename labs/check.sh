#!/usr/bin/env bash
# Start every lab and confirm it fails the way its write-up says. Spoilers inside.
#   labs/check.sh        every lab
#   labs/check.sh 3 7    just these
set -euo pipefail
cd "$(dirname "$0")/.."
k() { kubectl --context "${PROFILE:-taskboard}" "$@"; }
lab() { k -n taskboard-lab "$@" 2>/dev/null; }
app() { k -n argocd get application taskboard-lab -o jsonpath="$1" 2>/dev/null; }
pods() { lab get pods -l "app.kubernetes.io/name=$1" -o jsonpath="$2"; }
event() { lab get events -o jsonpath='{range .items[*]}{.reason}{" "}{.message}{"\n"}{end}' | grep -q "$1"; }
missing() { ! lab get "$1" "$2" >/dev/null; }

lab_1() { pods taskboard-web '{..waiting.reason}' | grep -q ImagePullBackOff; }
lab_2() { event 'Readiness probe failed.*404' && missing deployment taskboard-web; }
lab_3() { [ "$(pods taskboard-postgres '{..containerStatuses[0].ready}')" = true ] &&
  [ -z "$(lab get endpointslices -l kubernetes.io/service-name=taskboard-postgres -o jsonpath='{..addresses}')" ] &&
  lab logs job/taskboard-migrate | grep -q 'database not ready'; }
lab_4() { event 'Readiness probe failed.*503' && [ "$(lab get job taskboard-migrate -o jsonpath='{.status.succeeded}')" = 1 ]; }
lab_5() { pods taskboard-api '{..reason}' | grep -q OOMKilled; }
lab_6() { app '{.status.operationState.message}' | grep -q taskboard-migrate && missing statefulset taskboard-postgres; }
lab_7() { [ "$(lab get events -o jsonpath='{range .items[*]}{.message}{"\n"}{end}' | grep -c 'Scaled down replica set taskboard-api')" -ge 1 ]; }
lab_8() { app '{.status.operationState}' | grep -q 'not permitted in project'; }
lab_9() { event 'FailedCreate.*violates PodSecurity' && [ -z "$(pods taskboard-web '{.items[*].metadata.name}')" ]; }

[ $# -gt 0 ] || set -- 1 2 3 4 5 6 7 8 9
failed=0
for n in "$@"; do
  labs/run.sh "$n" >/dev/null
  deadline=$((SECONDS + 300))
  until "lab_$n"; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "lab $n: did NOT fail as described"
      app '{.status.operationState.message}' && echo
      lab get pods,events || true
      failed=1
      continue 2
    fi
    sleep 5
  done
  echo "lab $n: fails as described"
done
labs/run.sh reset
exit "$failed"
