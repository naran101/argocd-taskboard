# argocd-taskboard

A small task manager, delivered to a local Kubernetes cluster with GitOps. The app is plain on
purpose: the interesting part is how a commit becomes a running release, and how you find out
why it didn't. It's a practice project, so there are also [nine break-fix labs](labs/README.md).

```mermaid
flowchart LR
  push[Push to main] --> ci[GitHub Actions:<br/>test, scan, deploy to a<br/>temporary cluster]
  ci --> images[(GHCR images<br/>amd64 + arm64)]
  ci --> tag[Commit new tag<br/>to the dev overlay]
  tag --> argo[Argo CD in minikube<br/>watches main]
  images --> argo
  argo --> dev[dev<br/>automatic]
  argo --> staging[staging<br/>after a pull request]
  argo --> prod[prod<br/>pull request + manual sync]
```

GitHub Actions never touches your cluster. Its last step is a commit, and Argo CD pulls from there.
That is why this works with a cluster on a laptop, and why CI holds no cluster credentials.

## Start it

You need Docker and three tools. The cluster takes 8 GB of memory, so set Docker Desktop's limit to
10 GB under Settings > Resources. Short on memory? `make up MEMORY=6g` also runs everything here, and
fits Docker Desktop's 8 GB setting. To change the size later, run `make down` first.

```sh
brew install minikube kubectl openssl
git clone https://github.com/naran101/argocd-taskboard.git && cd argocd-taskboard
make up        # creates a minikube profile called "taskboard"
make status    # repeat until everything is Healthy; the first run takes several minutes
```

Then open each part in its own terminal:

| Command | Opens |
|---|---|
| `make argocd` | Argo CD, https://localhost:8080 (it prints the password; the browser will warn about the self-signed certificate) |
| `make app ENV=dev` | The task manager, http://localhost:8081. Also `staging` and `prod` |
| `make grafana` | Grafana, http://localhost:8082 |

Prod starts **OutOfSync** on purpose. Look at the diff in Argo CD, then press Sync.

`make down` deletes the cluster and its data. The scripts always name the `taskboard` context and
leave your current one alone, so they can't touch another cluster you're signed in to.

## Release something

1. Change something in `app/` and push to `main`. When CI passes, it commits the new tag to dev.
   Argo CD checks Git every few minutes; press Refresh if you don't want to wait.
2. Promote it. Either run the **Promote** workflow and open the pull request it links to, or do it locally:
   ```sh
   git switch -c promote-staging && scripts/promote.sh dev staging
   git commit -am "Promote to staging" && git push -u origin HEAD
   ```
3. Merge, and staging updates itself. Repeat with `staging prod`, then press Sync on prod.

**Roll back** with `git revert` on the release commit. The rollback button in Argo CD doesn't work
while automatic sync is on, and Git would no longer say what's running.

## Where things are

| Path | What |
|---|---|
| `app/api`, `app/web` | FastAPI service with SQL migrations; static page behind nginx |
| `deploy/base` | Everything the app needs, in sync-wave order |
| `deploy/overlays/ENV` | What differs per environment. `release/` holds only the image tag |
| `deploy/components/ha` | Autoscaler and disruption budgets, used by staging and prod |
| `argocd/install` | Argo CD itself, pinned |
| `argocd/root.yaml` | The one thing applied by hand; it manages `argocd/apps` |
| `platform/monitoring` | Our scrape config and alerts, added to the kube-prometheus-stack Helm chart |
| `tests/cluster` | What CI proves on a temporary minikube cluster |
| `labs` | Break-fix practice |

## Decisions worth being able to defend

| Choice | Why | The cost |
|---|---|---|
| CI commits the tag; Argo CD deploys | Git holds the full release history, and CI has no cluster access | CI writes to `main`, so branch protection needs an exception for it |
| Kustomize for our app, Helm for others' | Overlays stay readable for one app; charts suit software you don't own | Two tools to know |
| Migration is a Sync hook in wave -1 | On a first install, PreSync runs before the database exists | Each migration must work with the previous app version, because old pods are still running |
| No `replicas` where there's an autoscaler | Otherwise Argo CD and the autoscaler undo each other | The Deployment briefly starts with one pod |
| Liveness ignores the database, readiness checks it | Restarting the API can't fix Postgres | If Postgres is down, every API pod goes unready together |
| Database password is created by the setup script | This repo is public | The password isn't in Git, so Git alone can't rebuild it. Sealed Secrets or External Secrets is the next step |
| One repo for app and deployment | Easy to follow | Larger teams split them, for separate permissions and quieter history |

## Limits

- Postgres is a single pod with no backups. Real environments need replication, backups and tested restores.
- All three environments share one cluster. That's fine for practice, not for real isolation.
- The app has no sign-in, so don't expose it.

## Work on the app

The API tests need a Postgres database whose name ends in `_test`:

```sh
docker run -d --name taskboard-test -p 5432:5432 -e POSTGRES_USER=taskboard \
  -e POSTGRES_DB=taskboard_test -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17.12-bookworm
python3 -m venv .venv && . .venv/bin/activate && pip install -r app/api/requirements-dev.txt
DB_NAME=taskboard_test make test
```

`make validate` renders every manifest and checks it against its schema.
