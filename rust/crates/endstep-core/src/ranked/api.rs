//! Chiamate REST del draft classificato, tutte sul gateway con i cookie (`/api/ranked-draft…`).
//! Nessuna si ripete da sola. Errore = l'esito intero (`data` è il corpo `{code?, error?}`).

use crate::net::api_client::{ApiOutcome, Body};
use crate::net::client::Client;
use crate::net::http::Method;
use serde_json::{Value, json};

type R<T> = Result<T, Box<ApiOutcome>>;

const BASE: &str = "/api/ranked-draft";

async fn call(client: &Client, method: Method, path: &str, body: Body) -> R<Value> {
    let o = client.request(method, &format!("{BASE}{path}"), body, "").await;
    if o.ok { Ok(o.data) } else { Err(Box::new(o)) }
}

fn run_of(v: Value) -> Value {
    v.get("run").cloned().unwrap_or(Value::Null)
}

/// `GET /api/ranked-draft`: l'hub.
pub async fn hub(client: &Client) -> R<Value> {
    call(client, Method::Get, "", Body::None).await
}

/// `POST /runs {productId}` ("Start sealed") → la run.
pub async fn start_sealed(client: &Client, product_id: &str) -> R<Value> {
    call(client, Method::Post, "/runs", Body::Json(json!({"productId": product_id}))).await.map(run_of)
}

/// `POST /pod-queue {productId}` ("Join the draft").
pub async fn join_pod(client: &Client, product_id: &str) -> R<()> {
    call(client, Method::Post, "/pod-queue", Body::Json(json!({"productId": product_id}))).await.map(|_| ())
}

/// `DELETE /pod-queue` ("Leave the pod").
pub async fn leave_pod(client: &Client) -> R<()> {
    call(client, Method::Delete, "/pod-queue", Body::None).await.map(|_| ())
}

/// `POST /ready` ("I’m ready", pod o partita).
pub async fn confirm(client: &Client) -> R<()> {
    call(client, Method::Post, "/ready", Body::None).await.map(|_| ())
}

/// `POST /run/queue {ratingRange}` ("Find a match"; None = il più vicino per primo) → la run.
pub async fn find_match(client: &Client, rating_range: Option<i64>) -> R<Value> {
    call(client, Method::Post, "/run/queue", Body::Json(json!({"ratingRange": rating_range}))).await.map(run_of)
}

/// `DELETE /run/queue` ("Stop looking") → la run.
pub async fn stop_looking(client: &Client) -> R<Value> {
    call(client, Method::Delete, "/run/queue", Body::None).await.map(run_of)
}

/// `POST /run/leave` ("Leave run") → la run.
pub async fn leave_run(client: &Client) -> R<Value> {
    call(client, Method::Post, "/run/leave", Body::None).await.map(run_of)
}

/// `GET /products/{id}/cards` → `{productId, name, cards:[{name, count}]}`.
pub async fn product_cards(client: &Client, id: &str) -> R<Value> {
    call(client, Method::Get, &format!("/products/{id}/cards"), Body::None).await
}

/// `id` della partita attiva con `dbId == db_id` (`GET /api/matches/active`), "" se nessuna.
pub async fn match_id_for(client: &Client, db_id: &str) -> R<String> {
    let o = client.request(Method::Get, "/api/matches/active", Body::None, "").await;
    if !o.ok {
        return Err(Box::new(o));
    }
    let key = |v: &Value| match v {
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    };
    Ok(o.data
        .as_array()
        .and_then(|a| a.iter().find(|m| m.get("dbId").is_some_and(|d| key(d) == db_id)))
        .and_then(|m| m.get("id").and_then(Value::as_str))
        .unwrap_or_default()
        .to_string())
}
