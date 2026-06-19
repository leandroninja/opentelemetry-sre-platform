# opentelemetry-sre-platform

[![CI](https://github.com/leandroninja/opentelemetry-sre-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/leandroninja/opentelemetry-sre-platform/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![OpenTelemetry](https://img.shields.io/badge/OpenTelemetry-1.24-blueviolet?logo=opentelemetry)](https://opentelemetry.io)
[![Python 3.11](https://img.shields.io/badge/Python-3.11-blue?logo=python)](https://python.org)

Plataforma SRE completa com instrumentação **OpenTelemetry**, exportação para **Datadog** e stack de observabilidade local com **Prometheus + Grafana + Jaeger**. Inclui definição de SLOs, alertas baseados em burn rate e runbooks de resposta a incidentes.

---

## Visão Geral

Este projeto demonstra a implementação prática de uma stack de observabilidade seguindo princípios SRE:

- **Instrumentação OTel** — API FastAPI com traces, métricas e logs via OpenTelemetry SDK
- **OTel Collector** — pipeline de telemetria com roteamento para múltiplos backends
- **SLOs definidos** — três SLOs com error budgets e burn rate thresholds
- **Alertas inteligentes** — PrometheusRules baseadas em burn rate (fast/slow burn)
- **Runbooks** — procedimentos documentados para resposta a incidentes
- **Deploy no GCP/GKE** — manifests Kubernetes e Terraform para infraestrutura

---

## Arquitetura

```
┌─────────────────────────────────────────────────────────────────┐
│                        sre-platform-api                         │
│              (FastAPI + OpenTelemetry SDK)                       │
│         traces │ metrics │ logs (via OTLP gRPC)                 │
└────────────────────────┬────────────────────────────────────────┘
                         │ OTLP/gRPC :4317
                         ▼
┌─────────────────────────────────────────────────────────────────┐
│                    OTel Collector                                │
│         (opentelemetry-collector-contrib)                        │
│                                                                  │
│  receivers: otlp, prometheus, filelog                            │
│  processors: batch, memory_limiter, resourcedetection            │
│  exporters: datadog, prometheus, jaeger                          │
└─────────┬──────────────────────┬──────────────────────┬─────────┘
          │                      │                      │
          ▼                      ▼                      ▼
   ┌─────────────┐      ┌──────────────┐      ┌────────────────┐
   │   Datadog   │      │  Prometheus  │      │    Jaeger      │
   │  APM + Logs │      │   :9090      │      │  :16686 (dev)  │
   │  + Metrics  │      └──────┬───────┘      └────────────────┘
   └─────────────┘             │
                               ▼
                        ┌─────────────┐
                        │   Grafana   │
                        │   :3000     │
                        │ SRE Overview│
                        └─────────────┘
```

### Componentes

| Componente | Tecnologia | Função |
|---|---|---|
| API | FastAPI + Python 3.11 | Aplicação instrumentada com OTel |
| OTel Collector | collector-contrib 0.99 | Coleta e roteamento de telemetria |
| Datadog | APM + Logs + Metrics | Observabilidade em produção |
| Prometheus | prom/prometheus 2.51 | Storage de métricas e avaliação de alertas |
| Grafana | grafana 10.4 | Dashboards de SRE e SLOs |
| Jaeger | all-in-one 1.57 | Visualização de traces em desenvolvimento |
| GKE | Google Kubernetes Engine | Plataforma de orquestração |

---

## SLOs Definidos

| SLO | Target | Janela | Error Budget |
|---|---|---|---|
| API Availability | 99.9% | 30 dias | 43.2 minutos/mês |
| Latência p95 < 200ms | 99% | 30 dias | 432 minutos/mês |
| Error Rate < 1% | 99.5% | 7 dias | 50.4 minutos/semana |

### Alertas de Burn Rate

Seguindo o modelo do SRE Workbook (Google), dois níveis de alerta por SLO:

- **Fast Burn (14.4x)** — queima 2% do budget/hora → page imediato
- **Slow Burn (6x)** — queima 5% do budget em 6h → ticket urgente
- **Ticket (3x)** — degradação gradual → investigar no próximo turno

---

## Como Rodar Localmente

### Pré-requisitos

- Docker e Docker Compose
- Python 3.11 (para testes e desenvolvimento)
- `make` (opcional, para atalhos)

### Subindo a Stack

```bash
git clone https://github.com/leandroninja/opentelemetry-sre-platform.git
cd opentelemetry-sre-platform

# com Datadog (opcional)
export DD_API_KEY=sua_chave_aqui

# sobe tudo
docker-compose up -d

# ou usando make
make up
```

### Acessando os Serviços

| Serviço | URL | Credenciais |
|---|---|---|
| API | http://localhost:8000 | — |
| API Docs (Swagger) | http://localhost:8000/docs | — |
| Prometheus | http://localhost:9090 | — |
| Grafana | http://localhost:3000 | admin / admin123 |
| Jaeger | http://localhost:16686 | — |

### Gerando Tráfego para Ver Traces

```bash
# health check
curl http://localhost:8000/health

# listar produtos
curl http://localhost:8000/products

# criar pedido
curl -X POST http://localhost:8000/orders \
  -H "Content-Type: application/json" \
  -d '{"product_id": "p1", "quantity": 2, "customer_email": "teste@exemplo.com"}'

# buscar pedido (use o id retornado acima)
curl http://localhost:8000/orders/{order_id}
```

---

## Deploy no Kubernetes (GKE)

### 1. Provisionar Infraestrutura com Terraform

```bash
cd terraform/

# criar arquivo de variáveis
cat > terraform.tfvars <<EOF
project_id   = "seu-projeto-gcp"
region       = "us-central1"
zone         = "us-central1-a"
environment  = "production"
node_count   = 2
machine_type = "e2-standard-2"
EOF

terraform init
terraform plan
terraform apply
```

### 2. Configurar kubectl

```bash
# o output do terraform mostra o comando exato
gcloud container clusters get-credentials sre-platform-production \
  --zone us-central1-a --project seu-projeto-gcp
```

### 3. Criar Namespace e Secret do Datadog

```bash
kubectl create namespace production
kubectl create namespace monitoring

kubectl create secret generic datadog-secret \
  --namespace monitoring \
  --from-literal=api-key=$DD_API_KEY
```

### 4. Aplicar Manifests

```bash
# manualmente
kubectl apply -f k8s/otel-collector/
kubectl apply -f k8s/app/
kubectl apply -f k8s/monitoring/

# ou usando make
make deploy-k8s
```

### 5. Verificar Deploy

```bash
kubectl get pods -n production
kubectl get pods -n monitoring

# ver logs da API
kubectl logs -n production -l app=sre-platform-api -f

# expor serviços localmente
make port-forward
```

---

## Estrutura do Repositório

```
opentelemetry-sre-platform/
├── app/
│   ├── api/
│   │   ├── main.py              # API FastAPI com instrumentação OTel completa
│   │   └── requirements.txt
│   └── Dockerfile               # multi-stage build, usuário não-root
├── otel/
│   └── collector/
│       └── config.yaml          # pipelines: traces, metrics, logs
├── sre/
│   ├── slos/
│   │   └── slo-definitions.yaml # 3 SLOs em formato OpenSLO
│   ├── alerting/
│   │   └── burn-rate-rules.yaml # PrometheusRule com fast/slow burn
│   └── runbooks/
│       ├── high-error-rate.md
│       └── high-latency.md
├── prometheus/
│   ├── prometheus.yml
│   └── rules/
│       └── slo-recording-rules.yaml
├── grafana/
│   ├── dashboards/
│   │   └── sre-overview.json
│   └── provisioning/
│       └── datasources.yaml
├── datadog/
│   ├── monitors/
│   │   └── slo-monitors.yaml    # 5 monitors incluindo SIEM
│   └── dashboards/
│       └── sre-overview-datadog.json
├── k8s/
│   ├── app/
│   ├── otel-collector/
│   └── monitoring/
├── terraform/
│   ├── main.tf                  # GKE + Workload Identity + Secret Manager
│   ├── variables.tf
│   └── outputs.tf
├── .github/
│   └── workflows/
│       └── ci.yml               # lint + test + build + trivy scan
├── docker-compose.yml
└── Makefile
```

---

## Desenvolvimento

```bash
# instalar dependências (dev)
cd app
pip install -r api/requirements.txt
pip install pytest pytest-asyncio httpx ruff

# rodar testes
make test

# lint
make lint

# rodar API localmente sem Docker
OTEL_SDK_DISABLED=true uvicorn app.api.main:app --reload --port 8000
```

---

## Autor

**Leandro Oliveira Moraes**  
GitHub: [@leandroninja](https://github.com/leandroninja)

---

## Referências

- [OpenTelemetry Documentation](https://opentelemetry.io/docs/) — LFS148
- [SRE Fundamentals — Linux Foundation LFS162](https://training.linuxfoundation.org/training/introduction-to-site-reliability-engineering-and-devops/)
- [GitOps Fundamentals — LFS169](https://training.linuxfoundation.org/training/introduction-to-gitops-lfs169/)
- [The SRE Workbook — Google](https://sre.google/workbook/table-of-contents/)
- [Datadog SRE Learning Path](https://learn.datadoghq.com/)
- [OpenSLO Specification](https://openslo.com/)
