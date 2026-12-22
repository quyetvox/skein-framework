use std::collections::HashMap;
use std::net::SocketAddr;

use axum::{
    extract::{DefaultBodyLimit, Path, Query},
    http::{header, HeaderValue, StatusCode},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use pbkdf2::pbkdf2_hmac;
use serde::Deserialize;
use serde_json::json;
use sha2::Sha256;

const MAX_BODY_BYTES: usize = 1024 * 1024;
const DEFAULT_ITERATIONS: u32 = 20_000;
const MAX_ITERATIONS: u32 = 200_000;

async fn security_headers(req: axum::extract::Request, next: Next) -> Response {
    let mut res = next.run(req).await;
    let headers = res.headers_mut();
    headers.insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    headers.insert(header::X_FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    headers.insert(
        header::REFERRER_POLICY,
        HeaderValue::from_static("no-referrer"),
    );
    res
}

async fn healthz() -> impl IntoResponse {
    Json(json!({ "ok": true }))
}

#[derive(Deserialize)]
struct ItemQuery {
    verbose: Option<String>,
}

async fn get_item(Path(id): Path<String>, Query(q): Query<ItemQuery>) -> Response {
    let id = id.trim();
    if id.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "status": 400, "detail": "Invalid item id." })),
        )
            .into_response();
    }
    if q.verbose.as_deref() == Some("true") {
        Json(json!({
            "id": id,
            "name": format!("item-{id}"),
            "priceCents": 1999,
            "inStock": true,
            "tags": ["backend", "benchmark", "rust"]
        }))
        .into_response()
    } else {
        Json(json!({ "id": id, "name": format!("item-{id}") })).into_response()
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct OrderInput {
    customer_id: Option<String>,
    sku: Option<String>,
    quantity: Option<i64>,
}

async fn create_order(body: Result<Json<OrderInput>, axum::extract::rejection::JsonRejection>) -> Response {
    let Json(input) = match body {
        Ok(v) => v,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "status": 400, "detail": "Invalid JSON body." })),
            )
                .into_response();
        }
    };
    let cid = input.customer_id.unwrap_or_default().trim().to_string();
    let sku = input.sku.unwrap_or_default().trim().to_string();
    let mut errors: HashMap<&str, Vec<&str>> = HashMap::new();
    if cid.is_empty() || cid.len() > 64 {
        errors.insert("customerId", vec!["must be 1..64 characters"]);
    }
    if sku.is_empty() || sku.len() > 64 {
        errors.insert("sku", vec!["must be 1..64 characters"]);
    }
    let qty = match input.quantity {
        Some(q) if (1..=1000).contains(&q) => q,
        _ => {
            errors.insert("quantity", vec!["must be an integer in [1, 1000]"]);
            0
        }
    };
    if !errors.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "status": 400, "errors": errors })),
        )
            .into_response();
    }
    (
        StatusCode::CREATED,
        Json(json!({
            "orderId": format!("ord-{cid}-{sku}"),
            "customerId": cid,
            "sku": sku,
            "quantity": qty,
            "totalCents": qty * 1999,
            "status": "created"
        })),
    )
        .into_response()
}

#[derive(Deserialize)]
struct HashInput {
    password: Option<String>,
    salt: Option<String>,
    iterations: Option<u32>,
}

async fn compute_hash(body: Result<Json<HashInput>, axum::extract::rejection::JsonRejection>) -> Response {
    let Json(input) = match body {
        Ok(v) => v,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "status": 400, "detail": "Invalid JSON body." })),
            )
                .into_response();
        }
    };
    let password = input.password.unwrap_or_default();
    let salt = input.salt.unwrap_or_default();
    let iterations = input.iterations.unwrap_or(DEFAULT_ITERATIONS);
    if password.is_empty() || salt.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "status": 400, "detail": "password and salt are required." })),
        )
            .into_response();
    }
    if iterations < 1 || iterations > MAX_ITERATIONS {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "status": 400, "detail": "iterations out of range." })),
        )
            .into_response();
    }
    let out = tokio::task::spawn_blocking(move || {
        let mut dk = [0u8; 32];
        pbkdf2_hmac::<Sha256>(password.as_bytes(), salt.as_bytes(), iterations, &mut dk);
        hex::encode(dk)
    })
    .await;
    match out {
        Ok(hex_digest) => Json(json!({
            "algorithm": "pbkdf2-sha256",
            "hex": hex_digest,
            "iterations": iterations
        }))
        .into_response(),
        Err(_) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(json!({ "status": 500, "detail": "Internal server error." })),
        )
            .into_response(),
    }
}

#[tokio::main]
async fn main() {
    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(8080);

    let app = Router::new()
        .route("/healthz", get(healthz))
        .route("/v1/items/:id", get(get_item))
        .route("/v1/orders", post(create_order))
        .route("/v1/hash", post(compute_hash))
        .layer(DefaultBodyLimit::max(MAX_BODY_BYTES))
        .layer(middleware::from_fn(security_headers));

    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    println!("rust-axum listening on http://{addr}");
    let listener = tokio::net::TcpListener::bind(addr).await.unwrap();
    axum::serve(listener, app).await.unwrap();
}
