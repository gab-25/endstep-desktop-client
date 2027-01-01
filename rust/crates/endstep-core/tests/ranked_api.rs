//! Chiamate REST del draft classificato e pool della run.
mod support;

use endstep_core::limited::{PoolSource, RunDeckError, api as lapi, parse_run_pool, run_deck_body, run_initial_split};
use endstep_core::net::client::Client;
use endstep_core::ranked::api;
use serde_json::{Value, json};
use std::sync::Arc;
use support::{FakeClock, FakeTransport, fixture, json_reply};

const GW: &str = "https://endstep.cc";

fn env() -> (FakeTransport, Arc<Client>) {
    let t = FakeTransport::default();
    let client = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(1000.0)));
    client.set_base_url(GW);
    (t, client)
}

fn fx(name: &str) -> Value {
    serde_json::from_str(&fixture(&format!("ranked/{name}.json"))).unwrap()
}

fn calls(t: &FakeTransport) -> Vec<(String, Value)> {
    t.requests()
        .iter()
        .map(|r| {
            let body = r.body.as_ref().and_then(|b| serde_json::from_slice(b).ok()).unwrap_or(Value::Null);
            (format!("{} {}", r.method.as_str(), r.url), body)
        })
        .collect()
}

#[tokio::test]
async fn rotte_e_corpi() {
    let (t, c) = env();
    let run = fx("run_active_bundle");
    t.route("/api/ranked-draft", json_reply(200, &fx("hub_guest").to_string()));
    t.route("/api/ranked-draft/runs", json_reply(201, &run.to_string()));
    for _ in 0..2 {
        t.route("/api/ranked-draft/pod-queue", json_reply(200, "{}"));
    }
    t.route("/api/ranked-draft/ready", json_reply(200, "{}"));
    for _ in 0..3 {
        t.route("/api/ranked-draft/run/queue", json_reply(200, &run.to_string()));
    }
    t.route("/api/ranked-draft/run/leave", json_reply(200, &run.to_string()));
    t.route("/api/ranked-draft/products/p1/cards", json_reply(200, &fx("product_cards").to_string()));

    assert_eq!(api::hub(&c).await.unwrap()["mode"], "public");
    assert_eq!(api::start_sealed(&c, "p1").await.unwrap()["status"], "active");
    api::join_pod(&c, "p1").await.unwrap();
    api::leave_pod(&c).await.unwrap();
    api::confirm(&c).await.unwrap();
    assert_eq!(api::find_match(&c, None).await.unwrap()["status"], "active");
    api::find_match(&c, Some(200)).await.unwrap();
    assert_eq!(api::stop_looking(&c).await.unwrap()["status"], "active");
    api::leave_run(&c).await.unwrap();
    assert_eq!(api::product_cards(&c, "p1").await.unwrap()["name"], "Vintage Cube");

    let r = format!("{GW}/api/ranked-draft");
    assert_eq!(
        calls(&t),
        vec![
            (format!("GET {r}"), Value::Null),
            (format!("POST {r}/runs"), json!({"productId": "p1"})),
            (format!("POST {r}/pod-queue"), json!({"productId": "p1"})),
            (format!("DELETE {r}/pod-queue"), Value::Null),
            (format!("POST {r}/ready"), Value::Null),
            (format!("POST {r}/run/queue"), json!({"ratingRange": null})),
            (format!("POST {r}/run/queue"), json!({"ratingRange": 200})),
            (format!("DELETE {r}/run/queue"), Value::Null),
            (format!("POST {r}/run/leave"), Value::Null),
            (format!("GET {r}/products/p1/cards"), Value::Null),
        ]
    );
}

#[tokio::test]
async fn errore_con_codice() {
    let (t, c) = env();
    t.route("/api/ranked-draft/pod-queue", json_reply(409, r#"{"code":"pod_cooldown","error":"Wait a moment."}"#));
    let e = api::join_pod(&c, "p1").await.unwrap_err();
    assert_eq!(e.status, 409);
    assert_eq!(e.data["code"], "pod_cooldown");
}

#[tokio::test]
async fn match_da_db_id() {
    let (t, c) = env();
    let list = r#"[{"id":"m1","dbId":41},{"id":"m2","dbId":42}]"#;
    t.route("/api/matches/active", json_reply(200, list));
    t.route("/api/matches/active", json_reply(200, list));
    assert_eq!(api::match_id_for(&c, "42").await.unwrap(), "m2");
    assert_eq!(api::match_id_for(&c, "99").await.unwrap(), "");
}

#[test]
fn pool_della_run() {
    let p = parse_run_pool(&fx("run_cards_bundle")).unwrap();
    assert_eq!(p.pool.source, PoolSource::Run);
    assert_eq!(p.pool.id, "d-run-1");
    assert_eq!(p.pool.cards.len(), 16);
    assert_eq!(p.mode, "pod_draft");
    assert!(p.deck.is_none());
    assert_eq!(p.pool.art["lightning bolt"].set_code, "lea");
    let s = parse_run_pool(&fx("run_cards_saved_bundle")).unwrap();
    assert_eq!(s.pool.art["lightning bolt"].set_code, "m10");
    assert_eq!(s.deck.unwrap().sideboard, vec!["Duress".to_string()]);
    assert!(parse_run_pool(&json!({"foo": 1})).is_none());
}

#[test]
fn divisione_con_deck_salvato() {
    let p = parse_run_pool(&fx("run_cards_saved_bundle")).unwrap();
    let (deck, rest, basics) = run_initial_split(&p, &[]);
    assert_eq!(deck, vec!["Lightning Bolt", "Lightning Bolt", "Counterspell", "Shock"]);
    assert_eq!(basics, vec![("Island".to_string(), 3), ("Forest".to_string(), 2)]);
    assert_eq!(rest.len(), 16 - 4);
    assert!(rest.contains(&"Duress".to_string()));
    assert!(!rest.contains(&"Shock".to_string()));
}

#[test]
fn divisione_sealed_senza_deck() {
    let mut v = fx("run_cards_bundle");
    v["mode"] = json!("sealed");
    let p = parse_run_pool(&v).unwrap();
    let (deck, rest, basics) = run_initial_split(&p, &[]);
    assert!(deck.is_empty());
    assert_eq!(rest.len(), 16);
    assert!(basics.is_empty());
    let d = parse_run_pool(&fx("run_cards_bundle")).unwrap();
    let (deck, rest, _) = run_initial_split(&d, &["Shock".to_string()]);
    assert_eq!(deck.len(), 15);
    assert_eq!(rest, vec!["Shock"]);
}

#[test]
fn corpo_del_deck() {
    let p = parse_run_pool(&fx("run_cards_bundle")).unwrap();
    let deck = vec!["Lightning Bolt".to_string(), "Shock".to_string()];
    let side = vec!["Counterspell".to_string()];
    let b = run_deck_body(&deck, &side, &[("Forest".to_string(), 2)], &p.pool.art);
    assert_eq!(b["mainboard"], json!(["Lightning Bolt", "Shock", "Forest", "Forest"]));
    assert_eq!(b["sideboard"], json!(["Counterspell"]));
    assert_eq!(
        b["art"],
        json!({"Lightning Bolt": {"setCode": "lea", "collectorNumber": "161"}, "Counterspell": {"setCode": "lea", "collectorNumber": "54"}})
    );
}

#[tokio::test]
async fn salva_il_deck() {
    let (t, c) = env();
    t.route("/api/ranked-draft/run/deck", json_reply(200, "{}"));
    t.route("/api/ranked-draft/run/deck", json_reply(400, &fx("run_deck_illegal_bundle").to_string()));
    t.route("/api/ranked-draft/run/deck", json_reply(400, r#"{"code":"deck_illegal","issues":[{"message":"Too many copies"}, 3]}"#));
    t.route("/api/ranked-draft/run/deck", json_reply(500, r#"{"error":"boom"}"#));
    let body = json!({"mainboard": [], "sideboard": [], "art": {}});
    lapi::save_run_deck(&c, &body).await.unwrap();
    match lapi::save_run_deck(&c, &body).await {
        Err(RunDeckError::Illegal(e, i)) => {
            assert_eq!(e, "This deck can't be used.");
            assert_eq!(i, vec!["Mainboard has 39 cards"]);
        }
        other => panic!("{other:?}"),
    }
    match lapi::save_run_deck(&c, &body).await {
        Err(RunDeckError::Illegal(e, i)) => {
            assert_eq!(e, "");
            assert_eq!(i, vec!["Too many copies", "3"]);
        }
        other => panic!("{other:?}"),
    }
    assert!(matches!(lapi::save_run_deck(&c, &body).await, Err(RunDeckError::Other(_))));
    let r = &t.requests()[0];
    assert_eq!(format!("{} {}", r.method.as_str(), r.url), format!("PUT {GW}/api/ranked-draft/run/deck"));
}

#[tokio::test]
async fn legge_le_carte_della_run() {
    let (t, c) = env();
    t.route("/api/ranked-draft/run/cards", json_reply(200, &fx("run_cards_bundle").to_string()));
    let p = lapi::fetch_run_pool(&c).await.unwrap();
    assert_eq!(p.pool.source, PoolSource::Run);
}
