PROFILE ?= taskboard
ENV ?= dev
K := kubectl --context $(PROFILE)

.PHONY: help up down status argocd app grafana test validate

help: ## Show this list
	@awk -F':.*## ' '/^[a-z]+:.*## / {printf "  make %-10s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

up: ## Create the cluster and deploy everything
	PROFILE=$(PROFILE) scripts/bootstrap.sh

down: ## Delete the cluster and all its data
	minikube delete --profile $(PROFILE)

status: ## Show every Argo CD application
	@$(K) -n argocd get applications

argocd: ## Open Argo CD at https://localhost:8080 (user admin)
	@echo "https://localhost:8080  user: admin  password: $$($(K) -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
	@$(K) -n argocd port-forward svc/argocd-server 8080:443

app: ## Open the task manager at http://localhost:8081 (ENV=dev, staging or prod)
	@echo "http://localhost:8081  ($(ENV))"
	@$(K) -n taskboard-$(ENV) port-forward svc/taskboard-web 8081:80

grafana: ## Open Grafana at http://localhost:8082 (user admin)
	@echo "http://localhost:8082  user: admin  password: $$($(K) -n monitoring get secret grafana-admin -o jsonpath='{.data.password}' | base64 -d)"
	@$(K) -n monitoring port-forward svc/monitoring-grafana 8082:80

test: ## Run the API tests (needs Postgres; see README)
	cd app/api && ruff format --check . && ruff check . && pytest -q

validate: ## Render every manifest and check it against its schema
	scripts/validate.sh
