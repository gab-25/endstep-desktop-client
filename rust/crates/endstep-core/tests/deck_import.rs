mod support;

use endstep_core::decks::deck_import::{LinkError, from_link};
use endstep_core::net::client::Client;
use serde_json::json;
use std::sync::Arc;
use support::{FakeClock, FakeReply, FakeTransport, json_reply};

fn client(t: &FakeTransport) -> Arc<Client> {
    let c = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(0.0)));
    c.set_base_url("https://endstep.cc");
    c
}

#[tokio::test]
async fn link_import_parses_text_and_site_name() {
    let t = FakeTransport::default();
    t.route("/api/decks/import-link", json_reply(200, &json!({"text": "4 Lightning Bolt\n20 Mountain", "label": "Moxfield", "name": "Burn\r\nv2 "}).to_string()));
    let r = from_link(&client(&t), " https://moxfield.com/decks/x ").await;
    assert_eq!(r.error, LinkError::None);
    assert_eq!(r.label, "Moxfield");
    assert_eq!(r.parsed.name, "Burn v2");
    assert_eq!(r.parsed.main.len(), 2);
    assert_eq!(t.requests()[0].body.as_deref(), Some(br#"{"url":"https://moxfield.com/decks/x"}"#.as_slice()));
}

#[tokio::test]
async fn link_import_errors() {
    let t = FakeTransport::default();
    t.route("/api/decks/import-link", json_reply(400, r#"{"code":"unsupported_site","error":"That site is not supported."}"#));
    let r = from_link(&client(&t), "https://x.com/d").await;
    assert_eq!(r.error, LinkError::Server("That site is not supported.".into()));
    assert_eq!(r.code, "unsupported_site");
    let t = FakeTransport::default();
    t.route("/api/decks/import-link", json_reply(500, r#"{"error":"Failed query: select…"}"#));
    assert_eq!(from_link(&client(&t), "u").await.error, LinkError::ImportFailed);
    let t = FakeTransport::default();
    t.route("/api/decks/import-link", FakeReply::Network);
    assert!(matches!(from_link(&client(&t), "u").await.error, LinkError::Network(_)));
    let t = FakeTransport::default();
    t.route("/api/decks/import-link", json_reply(200, r#"{"label":"x"}"#));
    assert_eq!(from_link(&client(&t), "u").await.error, LinkError::ImportFailed);
    let t = FakeTransport::default();
    t.route("/api/decks/import-link", json_reply(200, r#"{"text":"","label":""}"#));
    let r = from_link(&client(&t), "https://archidekt.com/decks/1").await;
    assert_eq!(r.error, LinkError::CameEmpty);
    assert_eq!(r.label, "archidekt", "senza label: la sorgente dal link");
    assert_eq!(from_link(&client(&t), "  ").await.error, LinkError::ImportFailed);
}
