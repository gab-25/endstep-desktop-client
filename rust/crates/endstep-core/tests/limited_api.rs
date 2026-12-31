mod support;

use endstep_core::limited::{PoolSource, SaveError, SaveProgress, api, parse_pool};
use endstep_core::net::cell_api::{CellApi, SocketCreds};
use endstep_core::net::client::Client;
use serde_json::{Value, json};
use std::sync::Arc;
use support::{FakeClock, FakeReply, FakeTransport, fixture, json_reply};

const GW: &str = "https://endstep.cc";
const CELL: &str = "https://c1.endstep.cc";
const DECK_ID: &str = "71de987e-f72e-4ebe-a008-953992aa17ca";

struct Env {
    t: FakeTransport,
    client: Arc<Client>,
    cell: Arc<CellApi>,
}

fn env() -> Env {
    let t = FakeTransport::default();
    let client = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(1000.0)));
    client.set_base_url(GW);
    let cell = CellApi::new(client.clone());
    Env { t, client, cell }
}

fn sock() -> SocketCreds {
    SocketCreds { origin: CELL.into(), bearer: "cellsecretAAA111".into() }
}

fn fx(name: &str) -> Value {
    serde_json::from_str(&fixture(&format!("draft/{name}.json"))).unwrap()
}

impl Env {
    fn calls(&self) -> Vec<String> {
        self.t.requests().iter().map(|r| format!("{} {}", r.method.as_str(), r.url)).collect()
    }
}

#[tokio::test]
async fn avvio_draft() {
    let e = env();
    e.t.route("/api/lobbies/L1/start", json_reply(200, &fx("lobby_draft_start").to_string()));
    let r = api::start_draft(&e.cell, &sock(), "L1").await;
    assert_eq!(r.unwrap(), "bd6622dd-a504-4fe9-ac9f-ae1d769470d7");
    assert_eq!(e.calls(), vec![format!("POST {CELL}/api/lobbies/L1/start")]);
    assert_eq!(e.t.requests()[0].header("Authorization"), Some("Bearer cellsecretAAA111"));
}

#[tokio::test]
async fn avvio_senza_cube() {
    let e = env();
    e.t.route("/api/lobbies/L1/start", json_reply(400, r#"{"error":"Host must select a cube before starting the draft"}"#));
    let err = api::start_draft(&e.cell, &sock(), "L1").await.unwrap_err();
    assert_eq!(err.status, 400);
    assert_eq!(err.data["error"], "Host must select a cube before starting the draft");
}

#[tokio::test]
async fn avvio_sealed() {
    let e = env();
    e.t.route("/api/lobbies/L1/sealed", json_reply(200, r#"{"format":"sealed"}"#));
    assert!(api::start_sealed(&e.cell, &sock(), "L1").await.is_ok());
    assert_eq!(e.calls(), vec![format!("POST {CELL}/api/lobbies/L1/sealed")]);
}

#[tokio::test]
async fn stato() {
    let e = env();
    e.t.route("/api/lobbies/L1/draft", json_reply(200, &fx("draft_state_first").to_string()));
    let s = api::fetch_state(&e.cell, &sock(), "L1").await.unwrap();
    assert_eq!(s.pack.len(), 14);
    assert_eq!(e.calls(), vec![format!("GET {CELL}/api/lobbies/L1/draft")]);
}

#[tokio::test]
async fn scelta() {
    let e = env();
    e.t.route("/api/drafts/D1/pick", json_reply(200, &fx("draft_pick")["response"].to_string()));
    let s = api::pick(&e.cell, &sock(), "D1", "Temporal Conqueror").await.unwrap();
    assert_eq!(s.pack.len(), 13);
    let req = &e.t.requests()[0];
    assert_eq!(e.calls(), vec![format!("POST {CELL}/api/drafts/D1/pick")]);
    let body: Value = serde_json::from_slice(req.body.as_ref().unwrap()).unwrap();
    assert_eq!(body, json!({"cardName": "Temporal Conqueror"}));
}

#[tokio::test]
async fn annulla_rifiutato() {
    let e = env();
    e.t.route("/api/drafts/D1/undo", json_reply(400, r#"{"error":"pack-already-passed"}"#));
    let err = api::undo(&e.cell, &sock(), "D1").await.unwrap_err();
    assert_eq!(err.data["error"], "pack-already-passed");
}

#[tokio::test]
async fn selezione_e_uscita() {
    let e = env();
    e.t.route("/api/drafts/D1/selection", FakeReply::Ok(endstep_core::net::http::HttpResponse { status: 204, headers: vec![], body: vec![] }));
    e.t.route("/api/drafts/D1/leave", json_reply(200, "{}"));
    assert!(api::select(&e.cell, &sock(), "D1", "X").await.is_ok());
    assert!(api::leave(&e.cell, &sock(), "D1").await.is_ok());
    assert_eq!(e.calls(), vec![format!("PUT {CELL}/api/drafts/D1/selection"), format!("POST {CELL}/api/drafts/D1/leave")]);
}

#[tokio::test]
async fn pool_draft_e_sealed() {
    let e = env();
    e.t.route("/api/drafts/D1/pool", json_reply(200, &fx("draft_pool").to_string()));
    e.t.route("/api/lobbies/L1/sealed-pool", json_reply(200, &fx("sealed_pool").to_string()));
    assert_eq!(api::fetch_pool(&e.cell, &sock(), PoolSource::Draft, "D1").await.unwrap().cards.len(), 42);
    assert_eq!(api::fetch_pool(&e.cell, &sock(), PoolSource::Sealed, "L1").await.unwrap().cards.len(), 84);
}

fn draft_pool() -> endstep_core::limited::Pool {
    parse_pool(&fx("draft_pool")).unwrap()
}

#[tokio::test]
async fn salva_e_reclama() {
    let e = env();
    e.t.route("/api/decks", json_reply(201, &fx("draft_deck_save")["response"].to_string()));
    e.t.route(&format!("/api/drafts/{}/pool/claim", draft_pool().id), json_reply(200, &fx("draft_pool_claim")["response"].to_string()));
    let mut progress = SaveProgress::default();
    let id = api::save_deck(&e.client, &e.cell, &sock(), &draft_pool(), &json!({"name": "x"}), &mut progress).await;
    assert_eq!(id.ok().unwrap(), DECK_ID);
    let calls = e.calls();
    assert_eq!(calls[0], format!("POST {GW}/api/decks"));
    assert_eq!(calls[1], format!("POST {CELL}/api/drafts/{}/pool/claim", draft_pool().id));
    assert_eq!(calls.len(), 2);
    let claim: Value = serde_json::from_slice(e.t.requests()[1].body.as_ref().unwrap()).unwrap();
    assert_eq!(claim, json!({"deckId": DECK_ID}));
}

#[tokio::test]
async fn claim_fallito_poi_ripreso() {
    let e = env();
    let claim_path = format!("/api/drafts/{}/pool/claim", draft_pool().id);
    e.t.route("/api/decks", json_reply(201, &fx("draft_deck_save")["response"].to_string()));
    e.t.route(&claim_path, FakeReply::Network);
    e.t.route(&claim_path, json_reply(200, r#"{"ok":true}"#));
    let mut progress = SaveProgress::default();
    let r = api::save_deck(&e.client, &e.cell, &sock(), &draft_pool(), &json!({}), &mut progress).await;
    assert!(matches!(r, Err(SaveError::Claim(_))));
    assert_eq!(progress.deck_id, DECK_ID);
    let r = api::save_deck(&e.client, &e.cell, &sock(), &draft_pool(), &json!({}), &mut progress).await;
    assert_eq!(r.ok().unwrap(), DECK_ID);
    assert_eq!(e.calls().iter().filter(|c| c.ends_with("/api/decks")).count(), 1);
}

#[tokio::test]
async fn deck_fallito() {
    let e = env();
    e.t.route("/api/decks", json_reply(400, r#"{"error":"bad"}"#));
    let mut progress = SaveProgress::default();
    let r = api::save_deck(&e.client, &e.cell, &sock(), &draft_pool(), &json!({}), &mut progress).await;
    assert!(matches!(r, Err(SaveError::Deck(_))));
    assert!(progress.deck_id.is_empty());
}

#[tokio::test]
async fn claim_sealed_senza_corpo() {
    let e = env();
    let pool = parse_pool(&fx("sealed_pool")).unwrap();
    e.t.route("/api/decks", json_reply(201, &fx("draft_deck_save")["response"].to_string()));
    e.t.route(&format!("/api/lobbies/{}/sealed-pool/claim", pool.id), json_reply(200, r#"{"ok":true}"#));
    let mut progress = SaveProgress::default();
    assert!(api::save_deck(&e.client, &e.cell, &sock(), &pool, &json!({}), &mut progress).await.is_ok());
    let req = &e.t.requests()[1];
    assert_eq!(req.url, format!("{CELL}/api/lobbies/{}/sealed-pool/claim", pool.id));
    assert!(req.body.is_none());
}

#[tokio::test]
async fn edizioni_e_cube() {
    let e = env();
    e.t.route("/api/forge/formats/draft-editions", json_reply(200, &fx("draft_editions").to_string()));
    e.t.route("/api/cubes", json_reply(200, r#"[{"id":"c1","name":"My cube"}]"#));
    assert_eq!(api::editions(&e.client).await.unwrap()["editions"].as_array().unwrap().len(), 6);
    assert_eq!(api::cubes(&e.client).await.unwrap().len(), 1);
    assert_eq!(e.calls(), vec![format!("GET {GW}/api/forge/formats/draft-editions"), format!("GET {GW}/api/cubes")]);
}
