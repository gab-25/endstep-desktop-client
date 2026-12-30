mod support;

use endstep_core::decks::card_search::{Printings, encode_component, fetch_names, matches_colors};
use endstep_core::net::client::Client;
use serde_json::json;
use std::sync::Arc;
use support::{FakeClock, FakeReply, FakeTransport, json_reply};

fn client(t: &FakeTransport) -> Arc<Client> {
    let c = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(0.0)));
    c.set_base_url("https://endstep.cc");
    c
}

#[test]
fn encode_like_encode_uri_component() {
    assert_eq!(encode_component("Lightning Bolt"), "Lightning%20Bolt");
    assert_eq!(encode_component("Ach! Hans, Run! (x) 'y' *"), "Ach!%20Hans%2C%20Run!%20(x)%20'y'%20*");
    assert_eq!(encode_component("Æther // Vial"), "%C3%86ther%20%2F%2F%20Vial");
}

#[test]
fn colors() {
    let red = json!({"colors": ["R"]});
    assert!(matches_colors(&red, &[]));
    assert!(matches_colors(&red, &["R".into()]));
    assert!(matches_colors(&json!({"colors": ["r"]}), &["R".into()]));
    assert!(!matches_colors(&red, &["U".into()]));
    assert!(matches_colors(&json!({"colors": []}), &["C".into()]));
    assert!(matches_colors(&json!({"name": "x"}), &["C".into()]));
    assert!(!matches_colors(&json!({}), &["C".into()]), "senza dati: fuori");
}

#[tokio::test]
async fn autocomplete_names() {
    let t = FakeTransport::default();
    t.route("/api/cards/autocomplete", json_reply(200, r#"{"data":["Lightning Bolt","",3,"Lightning Helix"]}"#));
    let names = fetch_names(&client(&t), "light ning").await.unwrap();
    assert_eq!(names, vec!["Lightning Bolt", "Lightning Helix"]);
    assert_eq!(t.requests()[0].url, "https://endstep.cc/api/cards/autocomplete?q=light%20ning");
    let t = FakeTransport::default();
    t.route("/api/cards/autocomplete", FakeReply::Network);
    assert_eq!(fetch_names(&client(&t), "x").await.unwrap_err().error, "network");
}

#[tokio::test]
async fn printings_pages_cache_and_failures() {
    let t = FakeTransport::default();
    t.route("/api/cards/printings", json_reply(200, r#"{"printings":[{"set":"M10","collectorNumber":"146","setName":"Magic 2010","scryfallId":"a","normal":"u1"},{"set":"","collectorNumber":"1"}],"hasMore":true}"#));
    t.route("/api/cards/printings", json_reply(200, r#"{"printings":[{"set":"m10","collectorNumber":"146"},{"set":"2X2","collectorNumber":"117"}],"hasMore":false}"#));
    let store = Printings::default();
    let c = client(&t);
    assert!(store.load_page(&c, "Lightning Bolt", 1).await.is_ok());
    let items = store.items("Lightning Bolt").unwrap();
    assert_eq!(items, vec![json!({"id": "a", "set": "m10", "set_name": "Magic 2010", "collector_number": "146", "printing": "m10:146", "image": "u1"})]);
    assert!(store.has_more("Lightning Bolt"));
    assert!(store.load_page(&c, "Lightning Bolt", 2).await.is_ok());
    let items = store.items("Lightning Bolt").unwrap();
    assert_eq!(items.len(), 2, "senza doppioni");
    assert!(!store.has_more("Lightning Bolt"));
    assert!(t.requests()[1].url.ends_with("printings?name=Lightning%20Bolt&page=2"));
    let t = FakeTransport::default();
    t.route("/api/cards/printings", json_reply(500, "{}"));
    let store = Printings::default();
    assert!(store.load_page(&client(&t), "X", 1).await.is_err());
    assert!(store.items("X").is_none(), "un errore non resta in cache");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn printings_concurrent_share_request() {
    let t = FakeTransport::default();
    let endstep_core::net::http::HttpResponse { .. } = endstep_core::net::http::HttpResponse { status: 0, headers: vec![], body: vec![] };
    t.route("/api/cards/printings", FakeReply::Delayed(100, endstep_core::net::http::HttpResponse {
        status: 200, headers: vec![("Content-Type".into(), "application/json".into())],
        body: br#"{"printings":[{"set":"m10","collectorNumber":"146"}],"hasMore":false}"#.to_vec() }));
    let store = Arc::new(Printings::default());
    let c = client(&t);
    let (a, b) = tokio::join!(store.load_page(&c, "Bolt", 1), store.load_page(&c, "Bolt", 1));
    assert!(a.is_ok() && b.is_ok());
    assert_eq!(t.requests().len(), 1);
}
