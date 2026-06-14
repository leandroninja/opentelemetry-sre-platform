# Runbook: Alta Latência (p95 > 200ms)

**Alerta:** `SLO_APILatency_FastBurn` / `SLO_APILatency_SlowBurn`  
**Severidade:** Page (crítico) / Warning  
**SLO afetado:** API Latency p95 < 200ms (target 99%)  
**Serviço:** `sre-platform-api`  
**Time:** Platform SRE  

---

## Resumo

Dispara quando a latência p95 da API ultrapassa 200ms de forma sustentada, consumindo o error budget de latência. O fast burn alerta quando o burn rate está acima de 14.4x em janelas de 1h e 5min simultâneas.

---

## 1. Diagnóstico Inicial

### 1.1 Confirmar e quantificar o problema

```bash
# latência p95 atual (últimos 5 minutos)
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=histogram_quantile(0.95, sum by(le) (rate(http_request_duration_seconds_bucket{job="sre-platform-api", route!="/health"}[5m]))) * 1000'

# latência por endpoint — identificar qual está lento
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=histogram_quantile(0.95, sum by(route, le) (rate(http_request_duration_seconds_bucket{job="sre-platform-api"}[5m]))) * 1000'

# p50 vs p95 vs p99 — entender a distribuição
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=histogram_quantile(0.99, sum by(le) (rate(http_request_duration_seconds_bucket{job="sre-platform-api"}[5m]))) * 1000'
```

### 1.2 Query Datadog APM — traces lentos

No Datadog APM, usar:
```
# Traces com latência > 500ms
service:sre-platform-api @duration:>500ms

# Agrupado por resource (endpoint)
# Usar "Analyze" → group by resource_name, avg de duration
```

### 1.3 Ver flame graphs dos spans lentos

No Datadog APM → selecionar trace lento → ver waterfall de spans.
Perguntas a responder:
- O tempo está no span da aplicação ou num filho (DB, HTTP externo)?
- Há spans com gap grande entre o início e o primeiro filho? (CPU bound)
- Algum span com `error: true` causando retry?

### 1.4 Comparar com Jaeger (dev/staging)

```
http://localhost:16686 → Operations: /orders → Min Duration: 200ms
```

---

## 2. Causas Comuns

### 2.1 CPU throttling nos pods

```bash
# verificar CPU throttling
kubectl top pods -n production -l app=sre-platform-api

# ver se há throttling nos cgroups
kubectl exec -n production <pod-name> -- cat /sys/fs/cgroup/cpu/cpu.stat | grep throttled
```

**Solução:** aumentar CPU request/limit no deployment. O requests.cpu baixo causa throttling mesmo com CPU disponível no node.

```yaml
# ajustar em k8s/app/deployment.yaml
resources:
  requests:
    cpu: "500m"   # era 250m
  limits:
    cpu: "1000m"
```

### 2.2 GC pause da JVM / Python GIL (se aplicável)

Para Python: verificar se há operações bloqueantes no event loop.

```bash
# ver se há muitos threads esperando
kubectl exec -n production <pod-name> -- python3 -c "
import threading
print('threads ativas:', threading.active_count())
"
```

### 2.3 OTel Collector com queue cheia — backpressure

Se o collector está com queue cheia, pode causar backpressure no SDK da app (o BatchSpanProcessor bloqueia).

```bash
# verificar métricas do collector
curl http://otel-collector:8888/metrics | grep -E "queue|dropped|refused"

# exporter queue utilization
curl http://otel-collector:8888/metrics | grep otelcol_exporter_queue
```

**Solução temporária:** se o Datadog estiver com problemas, remover o exporter datadog da pipeline de traces e manter só o jaeger local.

### 2.4 Deploy recente com regressão de performance

```bash
# comparar latência antes/depois do deploy
# no Datadog: APM → Comparar versões de deployment
# ou no Prometheus com recording rules

curl -s "http://prometheus:9090/api/v1/query_range" \
  --data-urlencode 'query=histogram_quantile(0.95, sum by(le) (rate(http_request_duration_seconds_bucket{job="sre-platform-api"}[5m]))) * 1000' \
  --data-urlencode 'start=2h ago' \
  --data-urlencode 'end=now' \
  --data-urlencode 'step=1m'
```

### 2.5 Aumento de tráfego (scaling necessário)

```bash
# ver request rate atual
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=sum(rate(http_requests_total{job="sre-platform-api"}[5m]))'

# escalar horizontalmente se necessário
kubectl scale deployment sre-platform-api -n production --replicas=4
```

---

## 3. Queries Úteis do Prometheus

```promql
# SLI de latência (fração de requests abaixo de 200ms)
sum(rate(http_request_duration_seconds_bucket{job="sre-platform-api", le="0.2", route!="/health"}[5m]))
/
sum(rate(http_request_duration_seconds_count{job="sre-platform-api", route!="/health"}[5m]))

# burn rate de latência
(1 - <query acima>) / 0.01

# latência por percentil — todos os quantis importantes
histogram_quantile(0.50, sum by(le)(rate(http_request_duration_seconds_bucket{job="sre-platform-api"}[5m])))
histogram_quantile(0.95, sum by(le)(rate(http_request_duration_seconds_bucket{job="sre-platform-api"}[5m])))
histogram_quantile(0.99, sum by(le)(rate(http_request_duration_seconds_bucket{job="sre-platform-api"}[5m])))
```

---

## 4. Rollback e Mitigação

```bash
# se foi causado por deploy:
kubectl rollout undo deployment/sre-platform-api -n production
kubectl rollout status deployment/sre-platform-api -n production

# se for carga inesperada — escalar pods:
kubectl scale deployment sre-platform-api -n production --replicas=5

# verificar HPA (se configurado):
kubectl get hpa -n production
```

---

## 5. Verificação de Resolução

Após a correção, aguardar ~5 minutos e verificar:

```bash
# p95 deve voltar abaixo de 200ms
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=histogram_quantile(0.95, sum by(le) (rate(http_request_duration_seconds_bucket{job="sre-platform-api",route!="/health"}[5m]))) * 1000'

# burn rate deve estar abaixo de 1
# o alerta SLO_APILatency_FastBurn vai silenciar automaticamente
# após 2 minutos sem o threshold ser atingido
```

---

## 6. Prevenção

- Configurar load testing no CI para detectar regressões de performance antes do deploy
- Revisar queries lentas periodicamente no APM
- Ajustar buckets do histograma se p95 ficar próximo do limite (adicionar le="0.1" e le="0.15")

---

*Última atualização: 2026-04-24*  
*Time: Platform SRE — leandroninja*
