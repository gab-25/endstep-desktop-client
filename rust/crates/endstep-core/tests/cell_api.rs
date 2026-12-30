mod support;

use endstep_core::net::api_client::Body;
use endstep_core::net::cell_api::{CellApi, SocketCreds, queue_request, route_key_for, valid_origin};
use endstep_core::net::client::Client;
use endstep_core::net::http::{HttpResponse, Method};
use serde_json::{Value, json};
use std::sync::Arc;
use support::{FakeClock, FakeReply, FakeTransport, json_reply};

const BEARER: &str = "cellsecretAAA111";
const OTHER: &str = "cellsecretBBB222";
const GW: &str = "https://endstep.cc";
const CELL: &str = "https://c1.endstep.cc";

struct Env {
    t: FakeTransport,
    clock: Arc<FakeClock>,
    cell: Arc<CellApi>,
}

fn env() -> Env {
    let t = FakeTransport::default();
    let clock = Arc::new(FakeClock::new(1000.0));
    let client = Client::new(Arc::new(t.clone()), clock.clone());
    client.set_base_url(GW);
    let cell = CellApi::new(client);
    Env { t, clock, cell }
}

fn sock() -> SocketCreds {
    SocketCreds { origin: CELL.into(), bearer: BEARER.into() }
}

impl Env {
    fn now_ms(&self) -> i64 {
        (endstep_core::runtime::Clock::unix_secs(self.clock.as_ref()) * 1000.0) as i64
    }

    fn token(&self, cell: &str, bearer: &str, exp_in_ms: i64) -> FakeReply {
        let now = self.now_ms();
        json_reply(200, &json!({"cell": cell, "origin": format!("https://{cell}.endstep.cc"), "bearer": bearer,
            "expiresAt": now + exp_in_ms, "sessionExpiresAt": now + 3_600_000}).to_string())
    }

    fn calls(&self) -> Vec<String> {
        self.t.requests().iter().map(|r| format!("{} {}", r.method.as_str(), r.url)).collect()
    }

    fn auth(&self, i: usize) -> Option<String> {
        self.t.requests()[i].header("Authorization").map(str::to_string)
    }
}

fn misdirected(cell: &str) -> FakeReply {
    json_reply(421, &json!({"code": "CELL_MISDIRECTED", "cell": cell}).to_string())
}

#[test]
fn route_keys() {
    assert_eq!(route_key_for("/queue"), "queue:self");
    assert_eq!(route_key_for("/queue/x"), "queue:self");
    assert_eq!(route_key_for("/lobbies/L1/launch"), "lobby:L1");
    assert_eq!(route_key_for("/lobbies/L1?x=1"), "lobby:L1");
    assert_eq!(route_key_for("/matches/M2"), "match:M2");
    assert_eq!(route_key_for("/drafts/D"), "draft:D");
    assert_eq!(route_key_for("/tournaments/T#a"), "tournament:T");
    assert_eq!(route_key_for("/lobbies"), "");
    assert_eq!(route_key_for("/lobbies/"), "");
    assert_eq!(route_key_for("/me"), "");
}

#[test]
fn origins() {
    assert!(valid_origin("c2", "https://c2.endstep.cc", "endstep.cc"));
    assert!(!valid_origin("c2", "https://c2.endstep.cc/", "endstep.cc"));
    assert!(!valid_origin("c2", "http://c2.endstep.cc", "endstep.cc"));
    assert!(!valid_origin("x2", "https://x2.endstep.cc", "endstep.cc"));
    assert!(!valid_origin("c2", "https://c2.endstep.cc", ""));
}

#[test]
fn bind_validates_cell_and_caps_routes() {
    let e = env();
    e.cell.bind("lobby:L", "evil");
    assert_eq!(e.cell.cell_for("lobby:L"), "");
    e.cell.bind("", "c1");
    for i in 0..70 {
        e.cell.bind(&format!("lobby:{i}"), "c2");
    }
    assert_eq!(e.cell.cell_for("lobby:0"), "", "le rotte più vecchie escono oltre 64");
    assert_eq!(e.cell.cell_for("lobby:69"), "c2");
}

#[tokio::test]
async fn routes_to_socket_cell_with_bearer() {
    let e = env();
    e.t.route("/api/lobbies/L1", json_reply(200, r#"{"id":"L1"}"#));
    let r = e.cell.request(Method::Patch, "/lobbies/L1", Body::Json(json!({"vsBot": true})), "", &sock()).await;
    assert!(r.ok);
    assert_eq!(e.calls(), vec!["PATCH https://c1.endstep.cc/api/lobbies/L1"]);
    assert_eq!(e.auth(0).as_deref(), Some("Bearer cellsecretAAA111"));
    assert_eq!(e.t.requests()[0].header("Cookie"), None);
}

#[tokio::test]
async fn misdirected_gets_token_and_retries_once() {
    let e = env();
    e.t.route("/api/lobbies", misdirected("c2"));
    e.t.route("/api/lobbies", json_reply(201, r#"{"id":"L9"}"#));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    let r = e.cell.request(Method::Post, "/lobbies", Body::Json(json!({"name": "x"})), "", &sock()).await;
    assert!(r.ok);
    assert_eq!(r.data, json!({"id": "L9"}));
    assert_eq!(e.calls(), vec![
        "POST https://c1.endstep.cc/api/lobbies",
        "POST https://endstep.cc/api/cells/token",
        "POST https://c2.endstep.cc/api/lobbies",
    ]);
    assert_eq!(e.t.requests()[1].body.as_deref(), Some(br#"{"cell":"c2"}"#.as_slice()));
    assert_eq!(e.auth(1), None, "token chiesto con i cookie");
    assert_eq!(e.auth(2).as_deref(), Some("Bearer cellsecretBBB222"));
    assert_eq!(e.t.requests()[2].body.as_deref(), Some(br#"{"name":"x"}"#.as_slice()));
    assert_eq!(e.cell.cell_for("lobby:L9"), "c2", "il tavolo creato si lega alla cell");
}

#[tokio::test]
async fn second_misdirected_is_returned() {
    let e = env();
    e.t.route("/api/lobbies/L1/launch", misdirected("c2"));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    let r = e.cell.request(Method::Post, "/lobbies/L1/launch", Body::None, "", &sock()).await;
    assert_eq!(r.status, 421);
    assert_eq!(e.calls().len(), 3, "un solo nuovo tentativo");
}

#[tokio::test]
async fn token_failure_returns_the_misdirected() {
    let e = env();
    e.t.route("/api/lobbies/L1", misdirected("c2"));
    e.t.route("/api/cells/token", json_reply(403, r#"{"error":"Forbidden"}"#));
    let r = e.cell.request(Method::Delete, "/lobbies/L1", Body::None, "", &sock()).await;
    assert_eq!(r.status, 421);
    assert_eq!(e.calls().len(), 2);
}

#[tokio::test]
async fn other_421_not_retried() {
    let e = env();
    e.t.route("/api/lobbies/L1", json_reply(421, r#"{"code":"SOMETHING_ELSE"}"#));
    let r = e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    assert_eq!(r.status, 421);
    assert_eq!(e.calls().len(), 1);
}

#[tokio::test]
async fn bound_route_goes_straight_to_cell() {
    let e = env();
    e.t.route("/api/lobbies/L1", json_reply(200, "{}"));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    e.cell.bind("lobby:L1", "c2");
    let r = e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    assert!(r.ok);
    assert_eq!(e.calls(), vec!["POST https://endstep.cc/api/cells/token", "GET https://c2.endstep.cc/api/lobbies/L1"]);
}

#[tokio::test]
async fn expired_token_is_requested_again() {
    let e = env();
    e.t.route("/api/lobbies/L1", json_reply(200, "{}"));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    e.cell.bind("lobby:L1", "c2");
    e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    e.clock.advance(300.0 - 6.0);
    e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    e.clock.advance(2.0);
    e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    let tokens = e.calls().iter().filter(|c| c.contains("cells/token")).count();
    assert_eq!(tokens, 2);
}

#[tokio::test]
async fn token_validation() {
    let e = env();
    e.cell.bind("lobby:L1", "c2");
    let now = e.now_ms();
    for bad in [
        json!({"cell": "c3", "origin": "https://c2.endstep.cc", "bearer": OTHER, "expiresAt": now + 1000, "sessionExpiresAt": now + 5000}),
        json!({"cell": "c2", "origin": "https://evil.cc", "bearer": OTHER, "expiresAt": now + 1000, "sessionExpiresAt": now + 5000}),
        json!({"cell": "c2", "origin": "https://c2.endstep.cc", "bearer": "con spazi", "expiresAt": now + 1000, "sessionExpiresAt": now + 5000}),
        json!({"cell": "c2", "origin": "https://c2.endstep.cc", "bearer": OTHER, "expiresAt": now - 1, "sessionExpiresAt": now + 5000}),
        json!({"cell": "c2", "origin": "https://c2.endstep.cc", "bearer": OTHER, "expiresAt": now + 9000, "sessionExpiresAt": now + 5000}),
        json!({"cell": "c2", "origin": "https://c2.endstep.cc", "bearer": OTHER, "expiresAt": "x", "sessionExpiresAt": now + 5000}),
    ] {
        let t = FakeTransport::default();
        let client = Client::new(Arc::new(t.clone()), e.clock.clone());
        client.set_base_url(GW);
        let cell = CellApi::new(client);
        cell.bind("lobby:L1", "c2");
        t.route("/api/cells/token", json_reply(200, &bad.to_string()));
        let r = cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
        assert_eq!(r.error, "cell_auth", "{bad}");
        assert_eq!(t.requests().len(), 1);
    }
}

#[tokio::test]
async fn unauthorized_drops_credentials_without_retry() {
    let e = env();
    e.t.route("/api/lobbies/L1", json_reply(401, r#"{"error":"Unauthorized"}"#));
    e.t.route("/api/lobbies/L1", json_reply(200, "{}"));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    e.cell.bind("lobby:L1", "c2");
    let r = e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    assert_eq!(r.status, 401);
    e.cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await;
    let tokens = e.calls().iter().filter(|c| c.contains("cells/token")).count();
    assert_eq!(tokens, 2, "dopo il 401 si chiede un nuovo token");
}

#[tokio::test]
async fn reset_during_token_discards_it() {
    let e = env();
    e.cell.bind("lobby:L1", "c2");
    let FakeReply::Ok(tok) = e.token("c2", OTHER, 600_000) else { unreachable!() };
    e.t.route("/api/cells/token", FakeReply::Delayed(150, tok));
    let cell = e.cell.clone();
    let task = tokio::spawn(async move { cell.request(Method::Get, "/lobbies/L1", Body::None, "", &sock()).await });
    tokio::time::sleep(std::time::Duration::from_millis(30)).await;
    e.cell.reset(None);
    let r = task.await.unwrap();
    assert_eq!(r.error, "cell_auth", "token della sessione vecchia scartato");
    assert_eq!(e.calls().len(), 1, "nessuna chiamata con il token vecchio");
    assert_eq!(e.cell.cell_for("lobby:L1"), "");
    assert!(!e.cell.has_credentials("c2"));
}

#[tokio::test]
async fn create_misdirected_to_c1_retries_on_gateway() {
    let e = env();
    e.t.route("/api/lobbies", misdirected("c1"));
    e.t.route("/api/lobbies", json_reply(201, r#"{"id":"L5"}"#));
    let r = e.cell.request(Method::Post, "/lobbies", Body::Json(json!({"n": 1})), "", &sock()).await;
    assert!(r.ok);
    assert_eq!(e.calls(), vec!["POST https://c1.endstep.cc/api/lobbies", "POST https://endstep.cc/api/lobbies"]);
    assert_eq!(e.auth(1), None);
}

#[tokio::test]
async fn queue_request_on_gateway_then_cell() {
    let e = env();
    e.t.route("/api/queue", misdirected("c2"));
    e.t.route("/api/queue", json_reply(200, r#"{"ok":true}"#));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    let client = e.cell.client();
    let r = queue_request(&client, Some(&e.cell), Method::Post, Body::Json(json!({"f": 1})), &sock()).await;
    assert!(r.ok);
    assert_eq!(e.calls(), vec![
        "POST https://endstep.cc/api/queue",
        "POST https://endstep.cc/api/cells/token",
        "POST https://c2.endstep.cc/api/queue",
    ]);
    assert_eq!(e.cell.cell_for("queue:self"), "c2");
    let r = queue_request(&client, Some(&e.cell), Method::Delete, Body::None, &sock()).await;
    assert!(r.ok);
    assert_eq!(e.calls().last().unwrap(), "DELETE https://c2.endstep.cc/api/queue");
    let r = queue_request(&client, None, Method::Get, Body::None, &sock()).await;
    assert_eq!(e.calls().last().unwrap(), "GET https://endstep.cc/api/queue");
    let _ = r;
}

#[tokio::test]
async fn bearer_never_in_logs() {
    let dir = support::tmp_dir("cell-log");
    endstep_core::log::configure(dir.clone(), true);
    let e = env();
    e.t.route("/api/lobbies/by-code/ABCD1234/join", misdirected("c2"));
    e.t.route("/api/cells/token", e.token("c2", OTHER, 600_000));
    e.t.route("/api/lobbies/by-code/ABCD1234/join", FakeReply::Ok(HttpResponse { status: 401, headers: vec![], body: vec![] }));
    e.cell.request(Method::Post, "/lobbies/by-code/ABCD1234/join", Body::None, "", &sock()).await;
    let text = std::fs::read_to_string(dir.join(format!("endstep-{}.log", endstep_core::log::today()))).unwrap_or_default();
    for s in [BEARER, OTHER, "ABCD1234"] {
        assert!(!text.contains(s), "{s} nel log");
    }
    let _: Value = json!(null);
}
