"""
API da plataforma SRE com instrumentação OpenTelemetry completa.
Traces, métricas e logs enviados pro OTel Collector via OTLP/gRPC.
"""

import os
import time
import uuid
import logging
import structlog

from fastapi import FastAPI, HTTPException, Request
from pydantic import BaseModel

# ── OTel SDK setup ──
from opentelemetry import trace, metrics
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.sdk.metrics import MeterProvider
from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
from opentelemetry.exporter.otlp.proto.grpc.metric_exporter import OTLPMetricExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.instrumentation.fastapi import FastAPIInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor  # auto-instrumeta chamadas http saintes
from opentelemetry.semconv.resource import ResourceAttributes

OTEL_ENDPOINT = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://otel-collector:4317")
SERVICE_NAME  = os.getenv("OTEL_SERVICE_NAME", "sre-platform-api")
ENV           = os.getenv("ENVIRONMENT", "development")

resource = Resource.create({
    ResourceAttributes.SERVICE_NAME:    SERVICE_NAME,
    ResourceAttributes.SERVICE_VERSION: "1.0.0",
    "deployment.environment":           ENV,
})

# configura traces
_trace_exporter = OTLPSpanExporter(endpoint=OTEL_ENDPOINT, insecure=True)
_trace_provider = TracerProvider(resource=resource)
_trace_provider.add_span_processor(BatchSpanProcessor(_trace_exporter))
trace.set_tracer_provider(_trace_provider)
tracer = trace.get_tracer(__name__)

# configura métricas
_metric_exporter = OTLPMetricExporter(endpoint=OTEL_ENDPOINT, insecure=True)
_metric_reader   = PeriodicExportingMetricReader(_metric_exporter, export_interval_millis=10000)
_meter_provider  = MeterProvider(resource=resource, metric_readers=[_metric_reader])
metrics.set_meter_provider(_meter_provider)
meter = metrics.get_meter(__name__)

# métricas custom
request_counter   = meter.create_counter("api.requests.total", description="Total de requests por endpoint")
order_counter     = meter.create_counter("api.orders.created", description="Total de pedidos criados")
latency_histogram = meter.create_histogram("api.request.duration", unit="ms", description="Latência por endpoint")

# logging estruturado com trace_id injetado
structlog.configure(
    processors=[
        structlog.stdlib.add_log_level,
        structlog.stdlib.add_logger_name,
        structlog.processors.TimeStamper(fmt="iso"),
        structlog.processors.JSONRenderer(),
    ],
    wrapper_class=structlog.stdlib.BoundLogger,
    logger_factory=structlog.stdlib.LoggerFactory(),
)
log = structlog.get_logger()

app = FastAPI(title="SRE Platform API", version="1.0.0")
FastAPIInstrumentor.instrument_app(app)

# dados em memória (só pra demo — não usar em prod)
fake_products = [
    {"id": "p1", "name": "Widget Alpha", "price": 29.99, "stock": 100},
    {"id": "p2", "name": "Widget Beta",  "price": 49.99, "stock": 50},
    {"id": "p3", "name": "Gadget Pro",   "price": 99.99, "stock": 25},
]
fake_orders: dict = {}


class OrderRequest(BaseModel):
    product_id: str
    quantity: int
    customer_email: str


@app.middleware("http")
async def telemetry_middleware(request: Request, call_next):
    start = time.time()
    response = await call_next(request)
    duration_ms = (time.time() - start) * 1000

    span = trace.get_current_span()
    ctx  = span.get_span_context()
    tid  = format(ctx.trace_id, "032x") if ctx.is_valid else "none"

    request_counter.add(1, {"endpoint": request.url.path, "method": request.method, "status": response.status_code})
    latency_histogram.record(duration_ms, {"endpoint": request.url.path})

    log.info("request", path=request.url.path, method=request.method,
             status=response.status_code, duration_ms=round(duration_ms, 2), trace_id=tid)
    return response


@app.get("/health")
def health_check():
    with tracer.start_as_current_span("health.check") as span:
        span.set_attribute("custom.check", "liveness")
        return {"status": "ok", "service": SERVICE_NAME, "timestamp": time.time()}


@app.get("/products")
def list_products():
    with tracer.start_as_current_span("products.list") as span:
        span.set_attribute("products.count", len(fake_products))
        return {"products": fake_products, "total": len(fake_products)}


@app.post("/orders")
def create_order(order: OrderRequest):
    with tracer.start_as_current_span("orders.create") as span:
        span.set_attribute("order.product_id", order.product_id)
        span.set_attribute("order.quantity", order.quantity)

        product = next((p for p in fake_products if p["id"] == order.product_id), None)
        if not product:
            span.set_attribute("error", True)
            raise HTTPException(status_code=404, detail="produto não encontrado")

        if order.quantity <= 0:
            raise HTTPException(status_code=400, detail="quantidade inválida")

        order_id  = str(uuid.uuid4())[:8]
        new_order = {
            "id":             order_id,
            "product_id":     order.product_id,
            "product_name":   product["name"],
            "quantity":       order.quantity,
            "total":          product["price"] * order.quantity,
            "customer_email": order.customer_email,
            "status":         "confirmed",
            "created_at":     time.time(),
        }
        fake_orders[order_id] = new_order

        span.set_attribute("order.id", order_id)
        span.set_attribute("order.total", new_order["total"])
        order_counter.add(1, {"product_id": order.product_id, "status": "confirmed"})

        log.info("order_created", order_id=order_id, product=product["name"],
                 total=new_order["total"])
        return new_order


@app.get("/orders/{order_id}")
def get_order(order_id: str):
    with tracer.start_as_current_span("orders.get") as span:
        span.set_attribute("order.id", order_id)
        if order_id not in fake_orders:
            span.set_attribute("error", True)
            raise HTTPException(status_code=404, detail="pedido não encontrado")
        return fake_orders[order_id]


@app.get("/metrics-summary")
def metrics_summary():
    # TODO: integrar com Prometheus API pra buscar valores reais
    return {
        "total_orders":   len(fake_orders),
        "total_products": len(fake_products),
        "service":        SERVICE_NAME,
        "environment":    ENV,
    }


@app.get("/version")
def version():
    return {"version": "1.0.0", "service": SERVICE_NAME}
