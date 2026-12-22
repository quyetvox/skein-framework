import hashlib
import os

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
import uvicorn

MAX_BODY_BYTES = 1024 * 1024
DEFAULT_ITERATIONS = 20000
MAX_ITERATIONS = 200000

app = FastAPI(openapi_url=None, docs_url=None, redoc_url=None)


@app.middleware("http")
async def security_and_limits(request: Request, call_next):
    cl = request.headers.get("content-length")
    if cl is not None:
        try:
            if int(cl) > MAX_BODY_BYTES:
                return JSONResponse(
                    {"status": 413, "detail": "Request body exceeds limit."},
                    status_code=413,
                    headers={
                        "x-content-type-options": "nosniff",
                        "x-frame-options": "DENY",
                        "referrer-policy": "no-referrer",
                    },
                )
        except ValueError:
            pass
    try:
        response = await call_next(request)
    except Exception:
        response = JSONResponse(
            {"status": 500, "detail": "Internal server error."},
            status_code=500,
        )
    response.headers["x-content-type-options"] = "nosniff"
    response.headers["x-frame-options"] = "DENY"
    response.headers["referrer-policy"] = "no-referrer"
    return response


@app.get("/healthz")
async def healthz():
    return {"ok": True}


@app.get("/v1/items/{item_id}")
async def get_item(item_id: str, verbose: str = "false"):
    trimmed = item_id.strip()
    if not trimmed:
        return JSONResponse({"status": 400, "detail": "Invalid item id."}, status_code=400)
    if verbose == "true":
        return {
            "id": trimmed,
            "name": f"item-{trimmed}",
            "priceCents": 1999,
            "inStock": True,
            "tags": ["backend", "benchmark", "python"],
        }
    return {"id": trimmed, "name": f"item-{trimmed}"}


@app.post("/v1/orders")
async def create_order(request: Request):
    raw = await request.body()
    if len(raw) > MAX_BODY_BYTES:
        return JSONResponse(
            {"status": 413, "detail": "Request body exceeds limit."},
            status_code=413,
        )
    try:
        body = await request.json()
    except Exception:
        return JSONResponse({"status": 400, "detail": "Invalid JSON body."}, status_code=400)
    if not isinstance(body, dict):
        return JSONResponse({"status": 400, "detail": "Expected JSON object."}, status_code=400)

    customer_id = body.get("customerId").strip() if isinstance(body.get("customerId"), str) else ""
    sku = body.get("sku").strip() if isinstance(body.get("sku"), str) else ""
    quantity = body.get("quantity")

    errors = {}
    if not customer_id or len(customer_id) > 64:
        errors["customerId"] = ["must be 1..64 characters"]
    if not sku or len(sku) > 64:
        errors["sku"] = ["must be 1..64 characters"]
    if not isinstance(quantity, int) or isinstance(quantity, bool) or quantity < 1 or quantity > 1000:
        errors["quantity"] = ["must be an integer in [1, 1000]"]
    if errors:
        return JSONResponse({"status": 400, "errors": errors}, status_code=400)

    return JSONResponse(
        {
            "orderId": f"ord-{customer_id}-{sku}",
            "customerId": customer_id,
            "sku": sku,
            "quantity": quantity,
            "totalCents": quantity * 1999,
            "status": "created",
        },
        status_code=201,
    )


@app.post("/v1/hash")
async def compute_hash(request: Request):
    try:
        body = await request.json()
    except Exception:
        return JSONResponse({"status": 400, "detail": "Invalid JSON body."}, status_code=400)
    if not isinstance(body, dict):
        return JSONResponse({"status": 400, "detail": "Expected JSON object."}, status_code=400)
    password = body.get("password") if isinstance(body.get("password"), str) else ""
    salt = body.get("salt") if isinstance(body.get("salt"), str) else ""
    iterations = body.get("iterations") if isinstance(body.get("iterations"), int) else DEFAULT_ITERATIONS

    if not password or not salt:
        return JSONResponse({"status": 400, "detail": "password and salt are required."}, status_code=400)
    if iterations < 1 or iterations > MAX_ITERATIONS:
        return JSONResponse({"status": 400, "detail": "iterations out of range."}, status_code=400)

    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt.encode("utf-8"), iterations, dklen=32)
    return {
        "algorithm": "pbkdf2-sha256",
        "hex": dk.hex(),
        "iterations": iterations,
    }


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8080"))
    print(f"python-fastapi listening on http://127.0.0.1:{port}", flush=True)
    uvicorn.run(app, host="127.0.0.1", port=port, access_log=False, log_level="error")
