import asyncio
import random
import time

from vorte import Vorte

app = Vorte(auto_load=False, dashboard=False)

heavy_payload = {
    "items": [
        {
            "id": i,
            "name": f"item_{i}",
            "value": random.random(),
            "tags": [f"tag_{j}" for j in range(5)],
            "metadata": {"created": "2025-01-01", "updated": "2025-06-01", "source": "benchmark"},
        }
        for i in range(100)
    ],
    "total": 100,
    "page": 1,
    "per_page": 100,
}


@app.get("/ping")
async def ping():
    return {"status": "ok", "timestamp": int(time.time() * 1000)}


@app.post("/serialize")
async def serialize(request):
    body = await request.json()
    body["benchmark_processed"] = True
    body["processed_at"] = int(time.time() * 1000)
    if "items" in body:
        body["item_count"] = len(body["items"])
    return body


@app.get("/compute")
async def compute():
    data = [random.random() for _ in range(1000)]
    sorted_data = sorted(data)
    return {
        "sorted": sorted_data[:10],
        "sum": sum(sorted_data),
        "min": sorted_data[0],
        "max": sorted_data[-1],
        "count": len(sorted_data),
    }


@app.get("/io-sim")
async def io_sim():
    await asyncio.sleep(0.005)
    return {"db_read": True, "rows": 42, "latency_ms": 5}
