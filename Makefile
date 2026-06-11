# Makefile — shortcuts pra trabalhar com a plataforma SRE
# uso: make <target>

.PHONY: help up down logs test lint build deploy-k8s port-forward clean

# target padrão — mostra ajuda
help:
	@echo "Targets disponíveis:"
	@echo "  up            - sobe toda a stack local (docker-compose)"
	@echo "  down          - para e remove containers"
	@echo "  logs          - acompanha logs de todos os serviços"
	@echo "  logs-api      - logs só da API"
	@echo "  test          - roda os testes com pytest"
	@echo "  lint          - roda ruff para linting do Python"
	@echo "  build         - faz build da imagem Docker da API"
	@echo "  deploy-k8s    - aplica todos os manifests kubernetes"
	@echo "  port-forward  - expoe Grafana e Jaeger localmente via kubectl"
	@echo "  clean         - remove volumes e dados locais"

# sobe toda a stack
up:
	docker-compose up -d
	@echo "Stack subindo... aguarde ~30s"
	@echo "API:        http://localhost:8000"
	@echo "API docs:   http://localhost:8000/docs"
	@echo "Prometheus: http://localhost:9090"
	@echo "Grafana:    http://localhost:3000 (admin/admin123)"
	@echo "Jaeger:     http://localhost:16686"

# para a stack
down:
	docker-compose down

# logs de todos os serviços
logs:
	docker-compose logs -f

# logs só da API
logs-api:
	docker-compose logs -f api

# roda testes — precisa do pytest instalado
test:
	cd app && pip install -q pytest pytest-asyncio httpx && \
	python -m pytest api/tests/ -v --tb=short

# linting com ruff
lint:
	ruff check app/api/ --fix

# build da imagem
build:
	docker build -t sre-platform-api:local ./app
	@echo "Imagem sre-platform-api:local criada"

# aplica os manifests no cluster k8s
# precisa estar conectado ao cluster certo!
deploy-k8s:
	@echo "Verificando conexão com o cluster..."
	kubectl cluster-info
	kubectl apply -f k8s/otel-collector/secret-template.yaml
	kubectl apply -f k8s/otel-collector/configmap.yaml
	kubectl apply -f k8s/otel-collector/daemonset.yaml
	kubectl apply -f k8s/app/deployment.yaml
	kubectl apply -f k8s/app/service.yaml
	kubectl apply -f k8s/monitoring/prometheus-deployment.yaml
	kubectl apply -f k8s/monitoring/grafana-deployment.yaml
	@echo "Manifests aplicados! Use 'make port-forward' pra acessar"

# expoe serviços do k8s localmente
port-forward:
	@echo "Iniciando port-forward (ctrl+c pra parar)..."
	kubectl port-forward -n monitoring svc/grafana 3000:3000 &
	kubectl port-forward -n monitoring svc/prometheus 9090:9090 &
	kubectl port-forward -n production svc/sre-platform-api 8000:80 &
	@echo "Grafana:    http://localhost:3000"
	@echo "Prometheus: http://localhost:9090"
	@echo "API:        http://localhost:8000"

# remove dados persistidos localmente
clean:
	docker-compose down -v
	@echo "Volumes removidos"
