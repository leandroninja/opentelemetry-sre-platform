"""
API principal da plataforma SRE.
Por enquanto só endpoints basicos, vou adicionar OTel depois.
"""

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
import time
import uuid

app = FastAPI(title="SRE Platform API", version="0.1.0")

# dados em memória por enquanto (dev only)
fake_products = [
    {"id": "p1", "name": "Widget Alpha", "price": 29.99, "stock": 100},
    {"id": "p2", "name": "Widget Beta", "price": 49.99, "stock": 50},
    {"id": "p3", "name": "Gadget Pro", "price": 99.99, "stock": 25},
]

fake_orders = {}


class OrderRequest(BaseModel):
    product_id: str
    quantity: int
    customer_email: str


@app.get("/health")
def health_check():
    return {"status": "ok", "timestamp": time.time()}


@app.get("/products")
def list_products():
    return {"products": fake_products, "total": len(fake_products)}


@app.post("/orders")
def create_order(order: OrderRequest):
    # verifica se produto existe
    product = next((p for p in fake_products if p["id"] == order.product_id), None)
    if not product:
        raise HTTPException(status_code=404, detail="produto nao encontrado")

    if order.quantity <= 0:
        raise HTTPException(status_code=400, detail="quantidade invalida")

    order_id = str(uuid.uuid4())[:8]
    new_order = {
        "id": order_id,
        "product_id": order.product_id,
        "product_name": product["name"],
        "quantity": order.quantity,
        "total": product["price"] * order.quantity,
        "customer_email": order.customer_email,
        "status": "confirmed",
        "created_at": time.time(),
    }
    fake_orders[order_id] = new_order
    return new_order


@app.get("/orders/{order_id}")
def get_order(order_id: str):
    if order_id not in fake_orders:
        raise HTTPException(status_code=404, detail="pedido nao encontrado")
    return fake_orders[order_id]


@app.get("/metrics-summary")
def metrics_summary():
    # TODO: buscar dados reais do prometheus aqui
    return {
        "total_orders": len(fake_orders),
        "total_products": len(fake_products),
    }
