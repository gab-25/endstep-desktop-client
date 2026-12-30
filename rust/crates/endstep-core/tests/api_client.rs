mod support;

use endstep_core::net::api_client::{ApiRequest, Body, execute};
use endstep_core::net::api_errors::{Described, describe};
use endstep_core::net::http::Method;
use serde_json::json;
use support::{FakeReply, FakeTransport, json_reply};
use endstep_core::net::http::HttpResponse;

const BASE: &str = "https://endstep.cc";
const UA: &str = "EndstepDesktop/9.9";

fn get(path: &str) -> ApiRequest {
    ApiRequest { method: Method::Get, path: path.into(), body: Body::None, bearer: String::new(), cookie_header: String::new() }
}

#[tokio::test]
async fn sends_user_agent_accept_and_cookies() {
    let t = FakeTransport::default();
    t.route("/api/me", json_reply(200, r#"{"id": 7.0}"#));
    let mut req = get("/api/me");
    req.cookie_header = "sid=abc".into();
    let r = execute(&t, BASE, UA, req).await;
    assert!(r.ok);
    assert_eq!(r.data, json!({"id": 7}));
    let sent = &t.requests()[0];
    assert_eq!(sent.url, "https://endstep.cc/api/me");
    assert_eq!(sent.header("User-Agent"), Some("EndstepDesktop/9.9"));
    assert_eq!(sent.header("Accept"), Some("application/json"));
    assert_eq!(sent.header("Cookie"), Some("sid=abc"));
    assert_eq!(sent.header("Content-Type"), None);
}

#[tokio::test]
async fn returns_set_cookie_lines_and_sends_json_body() {
    let t = FakeTransport::default();
    t.route("/api/auth/login", FakeReply::Ok(HttpResponse { status: 200, headers: vec![
        ("Content-Type".into(), "application/json".into()), ("Set-Cookie".into(), "sid=xyz; Path=/".into())], body: b"{}".to_vec() }));
    let mut req = get("api/auth/login");
    req.method = Method::Post;
    req.body = Body::Json(json!({"u": "a", "a": 1}));
    let r = execute(&t, "https://endstep.cc/", UA, req).await;
    assert_eq!(r.set_cookie_lines, vec!["Set-Cookie: sid=xyz; Path=/".to_string()]);
    let sent = &t.requests()[0];
    assert_eq!(sent.url, "https://endstep.cc/api/auth/login");
    assert_eq!(sent.body.as_deref(), Some(br#"{"a":1,"u":"a"}"#.as_slice()));
    assert_eq!(sent.header("Content-Type"), Some("application/json"));
}

#[tokio::test]
async fn string_body_is_sent_as_is() {
    let t = FakeTransport::default();
    let mut req = get("/x");
    req.method = Method::Put;
    req.body = Body::Text("già json".into());
    execute(&t, BASE, UA, req).await;
    assert_eq!(t.requests()[0].body.as_deref(), Some("già json".as_bytes()));
}

#[tokio::test]
async fn bearer_request_omits_cookies_and_set_cookie() {
    let t = FakeTransport::default();
    t.route("/cell", FakeReply::Ok(HttpResponse { status: 200, headers: vec![
        ("Content-Type".into(), "application/json".into()), ("Set-Cookie".into(), "x=1".into())], body: b"{}".to_vec() }));
    let mut req = get("https://c1.endstep.cc/cell");
    req.bearer = "ecb1.tok".into();
    req.cookie_header = "sid=abc".into();
    let r = execute(&t, BASE, UA, req).await;
    let sent = &t.requests()[0];
    assert_eq!(sent.url, "https://c1.endstep.cc/cell");
    assert_eq!(sent.header("Authorization"), Some("Bearer ecb1.tok"));
    assert_eq!(sent.header("Cookie"), None);
    assert!(r.set_cookie_lines.is_empty(), "con bearer i cookie della risposta non si salvano");
}

#[tokio::test]
async fn bad_json_body_gives_bad_json_error() {
    let t = FakeTransport::default();
    t.route("/api/x", json_reply(200, r#"{"a":"#));
    let r = execute(&t, BASE, UA, get("/api/x")).await;
    assert!(!r.ok);
    assert_eq!(r.error, "bad_json");
    assert_eq!(r.status, 200);
    assert!(r.protocol_error.is_some());
    assert_eq!(r.raw, br#"{"a":"#.to_vec());
}

#[tokio::test]
async fn literal_null_json_is_ok() {
    let t = FakeTransport::default();
    t.route("/api/x", json_reply(200, "null"));
    let r = execute(&t, BASE, UA, get("/api/x")).await;
    assert!(r.ok);
    assert!(r.data.is_null());
}

#[tokio::test]
async fn network_error() {
    let t = FakeTransport::default();
    t.route("/api/x", FakeReply::Network);
    let r = execute(&t, BASE, UA, get("/api/x")).await;
    assert!(!r.ok);
    assert_eq!(r.error, "network");
    assert_eq!(r.status, 0);
}

#[tokio::test(start_paused = true)]
async fn timeout_is_network_error() {
    let t = FakeTransport::default();
    t.route("/api/x", FakeReply::Hang);
    let r = execute(&t, BASE, UA, get("/api/x")).await;
    assert_eq!(r.error, "network");
}

#[tokio::test]
async fn empty_json_body_is_not_error() {
    let t = FakeTransport::default();
    t.route("/api/x", json_reply(204, ""));
    let r = execute(&t, BASE, UA, get("/api/x")).await;
    assert!(r.ok);
    assert!(r.data.is_null());
    assert_eq!(r.error, "");
}

#[tokio::test]
async fn http_error_and_text_body() {
    let t = FakeTransport::default();
    t.route("/api/x", FakeReply::Ok(HttpResponse { status: 500, headers: vec![("content-type".into(), "text/plain".into())], body: b"boom".to_vec() }));
    let r = execute(&t, BASE, UA, get("/api/x")).await;
    assert!(!r.ok);
    assert_eq!(r.error, "http");
    assert_eq!(r.data, json!("boom"));
}

#[tokio::test]
async fn binary_body_has_raw_and_empty_text() {
    let t = FakeTransport::default();
    t.route("/r", FakeReply::Ok(HttpResponse { status: 200, headers: vec![("Content-Type".into(), "application/octet-stream".into())], body: vec![0x1f, 0x8b, 1] }));
    let r = execute(&t, BASE, UA, get("/r")).await;
    assert!(r.ok);
    assert_eq!(r.data, json!(""));
    assert_eq!(r.raw, vec![0x1f, 0x8b, 1]);
}

#[tokio::test]
async fn request_log_redacts_cookie_and_bearer() {
    let dir = support::tmp_dir("api-log");
    endstep_core::log::configure(dir.clone(), true);
    let t = FakeTransport::default();
    t.route("/api/lobbies/by-code/ABCD1234/join", FakeReply::Ok(HttpResponse { status: 403, headers: vec![], body: vec![] }));
    let mut req = get("/api/lobbies/by-code/ABCD1234/join?ticket=est1.secret");
    req.cookie_header = "sid=SEGRETO".into();
    execute(&t, BASE, UA, req).await;
    let mut req = get("/api/x");
    req.bearer = "ecb1.TOKEN".into();
    t.route("/api/x", FakeReply::Network);
    execute(&t, BASE, UA, req).await;
    let text = std::fs::read_to_string(dir.join(format!("endstep-{}.log", endstep_core::log::today()))).unwrap();
    for s in ["SEGRETO", "ecb1.TOKEN", "ABCD1234", "est1.secret"] {
        assert!(!text.contains(s), "{s} nel log: {text}");
    }
    assert!(text.contains("richiesta HTTP fallita"));
}

#[test]
fn describe_errors() {
    assert_eq!(describe("network", 0, &json!(null)), Described::Network);
    assert_eq!(describe("http", 400, &json!({"error": "Deck illegal", "issues": [{"cardName": "Bolt", "message": "banned"}, {"message": "too few"}, {"x": 1}]})),
        Described::Text("Deck illegal (Bolt banned; too few)".into()));
    assert_eq!(describe("http", 400, &json!({"message": "Nope"})), Described::Text("Nope".into()));
    assert_eq!(describe("http", 500, &json!({"code": "E1"})), Described::Status { status: 500, code: "E1".into() });
    assert_eq!(describe("http", 404, &json!("testo")), Described::Status { status: 404, code: String::new() });
}
