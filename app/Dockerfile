# --- stage 1: build das dependencias ---
FROM python:3.11-slim AS builder

WORKDIR /build

COPY api/requirements.txt .

RUN pip install --no-cache-dir --user -r requirements.txt


# --- stage 2: imagem final ---
FROM python:3.11-slim

WORKDIR /app

# usuario nao-root por segurança
RUN groupadd -g 10001 appgroup && \
    useradd -u 10001 -g appgroup -s /bin/false -M appuser

# copia dependencias do stage de build
COPY --from=builder /root/.local /home/appuser/.local

COPY api/ .

# garante que o usuario tem acesso
RUN chown -R appuser:appgroup /app

USER appuser

# variaveis de ambiente padrão do OTel — podem ser sobrescritas no k8s/compose
ENV OTEL_EXPORTER_OTLP_ENDPOINT="http://otel-collector:4317"
ENV OTEL_SERVICE_NAME="sre-platform-api"
ENV OTEL_RESOURCE_ATTRIBUTES="service.team=platform-sre"
ENV ENVIRONMENT="production"
ENV APP_VERSION="0.1.0"
ENV PATH="/home/appuser/.local/bin:${PATH}"

EXPOSE 8000

# healthcheck pra o docker/k8s saber se ta vivo
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')" || exit 1

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
