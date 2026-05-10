# opentelemetry-sre-platform

Plataforma SRE com OpenTelemetry, Prometheus, Grafana e Datadog.

## Stack

- FastAPI instrumentada com OTel
- OTel Collector
- Prometheus + Grafana
- Datadog (traces, metrics, logs)

## Como rodar

```bash
docker-compose up -d
```

App disponível em http://localhost:8000

## TODO

- [ ] adicionar SLOs
- [ ] kubernetes manifests
- [ ] terraform GKE
