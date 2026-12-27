# Break-fix labs

Each lab deploys the app with **one** thing wrong, in its own `taskboard-lab` namespace. Treat it like
an interview: say out loud what you see, what you suspect and what you'll check next, before you run it.

```sh
labs/run.sh 1        # start a lab; wait about two minutes
labs/run.sh reset    # clean up
```

Rules: use `kubectl` and Argo CD only. Don't open `labs/scenarios/` until you've named the cause.

**To fix one properly**, go through Git: edit `labs/scenarios/0N` on a branch, push it, then run
`labs/run.sh N your-branch`. Editing the cluster won't last, because Argo CD puts it back.

A useful order for any of them:

1. Argo CD: is it the **sync** that failed, or the **health** of something that synced?
2. Which sync wave did it stop in? Everything after that wave won't exist yet.
3. `kubectl -n taskboard-lab get pods`, then `describe`, then events, then logs.
4. If there's no pod at all, look at whatever should have created it.

---

## Lab 1: The page won't load
The API is healthy. The web page isn't.

<details><summary>Hint</summary>

What state is the web pod in, and does it have any logs? Why not?
</details>
<details><summary>Answer</summary>

`ImagePullBackOff`: the web image tag doesn't exist. `describe pod` shows the registry's "not found".
There are no logs because the container never started.

**They may ask:** *How do you stop this reaching prod?* Tags are written by CI only after the push
succeeds, and prod gets the same tag that already ran in staging.
*What if the tag exists but the pull still fails?* Registry credentials, a missing CPU architecture, or rate limits.
</details>

## Lab 2: Running, but not ready
The API pods say Running. There's no web page anywhere.

<details><summary>Hint</summary>

Look at the READY column, then at the pod's events. Then ask why the web Deployment doesn't exist.
</details>
<details><summary>Answer</summary>

The readiness probe asks for `/ready`, which returns 404; the real path is `/readyz`. The API never
becomes healthy, so Argo CD never moves on to wave 1, where the web Deployment lives.

**They may ask:** *Liveness, readiness and startup probes: what does each do on failure?* Liveness
restarts the container, readiness removes the pod from Service endpoints, and startup holds the other two back until it passes.
*Why not check the database in the liveness probe?* A database outage would restart every API pod and fix nothing.
</details>

## Lab 3: The migration can't find the database
Postgres is running and ready. The migration job disagrees.

<details><summary>Hint</summary>

The job uses a Service name. What does that Service point at?
`kubectl -n taskboard-lab get endpointslices`
</details>
<details><summary>Answer</summary>

The Postgres Service's selector doesn't match the pod's labels, so it has no endpoints. The Service is
headless, so with no endpoints its name doesn't resolve either, and it looks like a DNS fault.

**They may ask:** *A Service isn't working. Walk me through it.* Endpoints first (selector and readiness),
then ports, then DNS, then network policy.
*Headless or normal Service?* Headless returns pod addresses directly, which suits StatefulSets.
</details>

## Lab 4: The migration works, the API doesn't
Both use the same database, password and image. Only one can connect.

<details><summary>Hint</summary>

The probe returns 503, not 404, so the API is answering. Compare the labels on the two pods, then list the network policies.
</details>
<details><summary>Answer</summary>

The API pods are missing the `taskboard/db-client: "true"` label. Everything is denied by default, and
that label is what opens the path to Postgres. The packets are dropped silently, so you see a timeout, not "connection refused".

**They may ask:** *Timeout or refused: what does each tell you?* Refused means something answered and nothing was
listening. A timeout usually means a drop: network policy, firewall or routing.
*Do policies always apply?* Only if the network plugin enforces them. That's why this cluster runs Calico.
</details>

## Lab 5: It keeps restarting
The API starts, dies, and starts again.

<details><summary>Hint</summary>

`describe pod` and read **Last State**. What does exit code 137 mean?
</details>
<details><summary>Answer</summary>

`OOMKilled`: the memory limit is 32Mi, less than the app needs just to start. 137 is 128 + 9, killed by SIGKILL.

**They may ask:** *How do you pick requests and limits?* From measured usage: requests near normal use, a memory limit with
headroom above the peak. *CPU limits?* Going over CPU throttles; going over memory kills. This repo sets no CPU limits, so
spare CPU can be used; some teams require them for predictability.
</details>

## Lab 6: Nothing gets created
Argo CD says it's syncing. There's no database, no API and no web page.

<details><summary>Hint</summary>

What is the sync waiting for? Read the operation's message, then look at that job's events.
</details>
<details><summary>Answer</summary>

The migration is a `PreSync` hook, so it runs before everything else, but it needs a service account, a ConfigMap and a
database that only the sync itself creates. It can never succeed on a first install. In `deploy/base` it's a `Sync` hook in wave -1.

**They may ask:** *When is PreSync right?* When what it needs already exists, such as a managed database.
*Phases or waves?* Phases are PreSync, Sync and PostSync. Waves order resources inside a phase, and each wave must be healthy before the next.
</details>

## Lab 7: The pods won't settle
Every resource looks valid, but API pods keep appearing and disappearing.

<details><summary>Hint</summary>

Two controllers disagree about one number. Watch `kubectl -n taskboard-lab get deploy,hpa -w`.
</details>
<details><summary>Answer</summary>

Git says `replicas: 1`; the autoscaler's minimum is 3. The autoscaler scales up, Argo CD's self-heal puts it back, and it repeats.
Fix it by leaving `replicas` out of Git whenever an autoscaler owns it.

**They may ask:** *You can't remove the field. Now what?* `ignoreDifferences` on `/spec/replicas`, plus
`RespectIgnoreDifferences=true` so a sync leaves it alone too.
</details>

## Lab 8: The sync is refused
Nothing is broken in the cluster. Argo CD won't deploy it.

<details><summary>Hint</summary>

Read the sync error word for word. Which object defines what this app is allowed to do?
</details>
<details><summary>Answer</summary>

Someone added a Secret. The `taskboard` AppProject blocks that kind, and one refused resource stops the whole sync.
Here the guard rail is right, so the fix is to remove the Secret, not to loosen the project.

**They may ask:** *How do you handle secrets with GitOps?* Sealed Secrets (encrypted in Git), External Secrets (a reference in Git,
the value in a vault such as Azure Key Vault), or SOPS. *How do you isolate teams in Argo CD?* A project each, limiting
repos, destinations and kinds, plus RBAC tied to single sign-on groups.
</details>

## Lab 9: A Deployment with no pods
The web Deployment exists. It has zero pods, not failing pods.

<details><summary>Hint</summary>

With no pod to describe, go one level up: Deployment, then ReplicaSet, then its events.
</details>
<details><summary>Answer</summary>

The container's `securityContext` is gone. The namespace enforces the **restricted** Pod Security Standard, so the API server
rejects each pod. Only the ReplicaSet's events say so.

**They may ask:** *How would you roll this out to an existing cluster?* Start with `warn` and `audit` labels, fix what they
report, then `enforce`. *What's similar on OpenShift?* Security Context Constraints, which also assign each namespace its own range of user IDs.
</details>

---

## Drills without a fault

- **Drift:** `kubectl -n taskboard-dev scale deploy taskboard-web --replicas 3`. Why does nothing change it back, even though self-heal is on? Then delete the Deployment. What happens now?
- **Manual sync:** promote to prod, read the diff, and explain each line before pressing Sync.
- **Rollback:** revert a release commit and time how long dev takes to go back.
- **Safe migration:** rename the `title` column with no downtime. You'll need more than one release.
- **Rebuild:** `make down && make up`. What came back from Git, and what was lost?
- **Stuck namespace:** start lab 6, then delete its Application and its namespace by hand while the sync is still waiting. Why does the namespace stay in Terminating? How do you get out of it safely?
- **Upgrade:** move Argo CD to a newer version. What do you read first?

<details><summary>Answers to drift, rebuild, stuck namespace and upgrade</summary>

- **Drift:** dev has no autoscaler and Git leaves `replicas` out, so Argo CD doesn't compare that field. A deleted Deployment is a real difference, so it's recreated.
- **Rebuild:** everything in Git comes back. The tasks, the database passwords and the Argo CD admin password don't. That gap is your disaster recovery plan.
- **Stuck namespace:** Argo CD puts a finalizer on running hook jobs, and you deleted the only thing that would remove it. `kubectl get namespace taskboard-lab -o yaml` names what's left under `status.conditions`. Find out which controller owns a finalizer before you clear it by hand; here it's safe because the Application is gone. `labs/run.sh reset` does it for you.
- **Upgrade:** the upgrade notes for every minor version in between, and the Kubernetes versions each one supports. Then run the **Full rehearsal** workflow on a branch.
</details>
