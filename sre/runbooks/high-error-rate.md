# Runbook: Alta Taxa de Erros (5xx)

**Alerta:** `SLO_APIErrorRate_FastBurn` / `SLO_APIAvailability_FastBurn`  
**Severidade:** Page (crítico)  
**SLO afetado:** API Availability (99.9%) e Error Rate < 1%  
**Serviço:** `sre-platform-api`  
**Time:** Platform SRE  

---

## Resumo

Este runbook cobre a resposta a um aumento na taxa de erros HTTP 5xx na `sre-platform-api`. O alerta dispara quando o burn rate do error budget ultrapassa 14.4x em uma janela de 1h+5min.

**Error budget:** 43.2 minutos de downtime total por mês (SLO 99.9%)

---

## Impacto Esperado

| Burn Rate | Impacto |
|-----------|---------|
| > 14.4x   | Esgota 2% do budget/hora — page imediato |
| > 6x      | Esgota 5% em 6h — ticket urgente |
| > 3x      | Degradação gradual — investigar |

---

## 1. Diagnóstico Inicial (primeiros 5 minutos)

### 1.1 Verificar o escopo do problema

```bash
# ver error rate atual (últimos 5 minutos)
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=sum(rate(http_requests_total{job="sre-platform-api",status=~"5.."}[5m])) / sum(rate(http_requests_total{job="sre-platform-api"}[5m])) * 100'

# ver quais endpoints estão falhando
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=sum by(route, status) (rate(http_requests_total{job="sre-platform-api",status=~"5.."}[5m]))'
```

### 1.2 Verificar logs de erro no Datadog

```
# Query Datadog Log Explorer:
service:sre-platform-api status:error -route:/health

# Filtrar por trace_id específico se tiver um span problemático:
service:sre-platform-api @trace_id:<ID_DO_TRACE>
```

### 1.3 Ver traces no Jaeger / Datadog APM

No Datadog APM: `service:sre-platform-api error:true` — ordenar por duração

No Jaeger local:
```
http://localhost:16686 → service: sre-platform-api → Tags: error=true
```

### 1.4 Checar saúde dos pods no Kubernetes

```bash
kubectl get pods -n production -l app=sre-platform-api
kubectl describe pod -n production -l app=sre-platform-api
kubectl logs -n production -l app=sre-platform-api --tail=100 -f
```

---

## 2. Causas Comuns e Soluções

### 2.1 Pod com OOM Kill ou CrashLoopBackOff

```bash
kubectl get events -n production --field-selector reason=OOMKilling
kubectl top pods -n production -l app=sre-platform-api
```

Solução: aumentar limits de memória no deployment e reiniciar.

```bash
kubectl rollout restart deployment/sre-platform-api -n production
```

### 2.2 OTel Collector sobrecarregado (erros de exportação)

Se os erros são de conexão com o collector:

```bash
kubectl logs -n monitoring -l app=otel-collector --tail=100 | grep -i error
# verificar métricas internas do collector
curl http://otel-collector:8888/metrics | grep otelcol_exporter
```

Solução: reiniciar o collector e verificar se o DD_API_KEY é válido.

### 2.3 Deploy recente com regressão

```bash
# verificar histórico de deploys
kubectl rollout history deployment/sre-platform-api -n production

# rollback imediato se necessário
kubectl rollout undo deployment/sre-platform-api -n production
```

### 2.4 Dependência externa indisponível

Verificar se alguma integração externa está falhando. Checar no Datadog:
```
service:sre-platform-api @http.status_code:502 OR @http.status_code:503
```

---

## 3. Procedimento de Escalation

```
1. Nível 1 (on-call engineer): primeiros 15 minutos
   → diagnosticar e tentar solução conhecida
   → se não resolver, escalar para Nível 2

2. Nível 2 (senior SRE / tech lead): até 30 minutos
   → avaliar rollback de deploy
   → decidir sobre feature flags / circuit breaker

3. Nível 3 (squad lead + stakeholders): se impacto ao usuário > 15 min
   → comunicação ao time de produto
   → atualizar status page se existir
```

---

## 4. Rollback de Emergência

```bash
# verificar qual versão está rodando
kubectl get deployment sre-platform-api -n production -o jsonpath='{.spec.template.spec.containers[0].image}'

# fazer rollback para versão anterior
kubectl rollout undo deployment/sre-platform-api -n production

# acompanhar o rollout
kubectl rollout status deployment/sre-platform-api -n production

# verificar se voltou ao normal
watch -n5 'curl -s http://api:8000/health | python3 -m json.tool'
```

---

## 5. Verificação Pós-Resolução

```bash
# confirmar que error rate voltou ao normal
# aguardar pelo menos 5 minutos após resolver

# query prometheus — error rate deve ser < 0.5%
curl -s "http://prometheus:9090/api/v1/query" \
  --data-urlencode 'query=sum(rate(http_requests_total{job="sre-platform-api",status=~"5.."}[5m])) / sum(rate(http_requests_total{job="sre-platform-api"}[5m])) * 100'

# verificar que burn rate voltou a < 1
# se estava em fast burn, pode demorar até 1h pra o alerta silenciar
```

---

## 6. Post-mortem

Após qualquer incidente com duração > 15 minutos ou impacto ao usuário:
- Criar issue no GitHub com label `post-mortem`
- Seguir template em `sre/templates/postmortem.md`
- Revisar e ajustar alertas se necessário
- Atualizar este runbook com aprendizados

---

*Última atualização: 2026-04-24*  
*Time: Platform SRE — leandroninja*
