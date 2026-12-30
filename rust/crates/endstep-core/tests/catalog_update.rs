mod support;

use endstep_core::catalog::{Catalog, CatalogDir, UpdateOutcome, UpdateState, update};
use endstep_core::net::http::HttpResponse;
use support::{FakeClock, FakeReply, FakeTransport, fixture_bytes, json_reply, tmp_dir};

const API: &str = "/bulk-data/oracle-cards";
const FILE: &str = "/oracle-cards/x.json";

fn meta(updated_at: &str, uri: &str) -> FakeReply {
    json_reply(200, &format!(r#"{{"object":"bulk_data","download_uri":"{uri}","updated_at":"{updated_at}"}}"#))
}

fn bulk(body: Vec<u8>) -> FakeReply {
    FakeReply::Ok(HttpResponse { status: 200, headers: vec![], body })
}

fn setup(name: &str) -> (CatalogDir, FakeTransport, FakeClock) {
    let t = FakeTransport::default();
    t.route(API, meta("2026-12-01T10:00:00.000+00:00", "https://data.scryfall.io/oracle-cards/x.json"));
    t.route(FILE, bulk(fixture_bytes("scryfall/oracle_cards_sample.json")));
    (CatalogDir { dir: tmp_dir(name) }, t, FakeClock::new(0.0))
}

fn state(d: &CatalogDir) -> UpdateState {
    serde_json::from_slice(&std::fs::read(d.state_path()).unwrap()).unwrap()
}

fn file_requests(t: &FakeTransport) -> usize {
    t.requests().iter().filter(|r| r.url.ends_with(FILE)).count()
}

#[tokio::test]
async fn primo_scaricamento() {
    let (d, t, c) = setup("upd-first");
    assert_eq!(update(&d, &t, &c, false).await, UpdateOutcome::Updated);
    assert_eq!(Catalog::load(&d.cards_path()).unwrap().cards.len(), 8);
    assert!(!d.bulk_path().exists());
    let st = state(&d);
    assert_eq!(st.updated_at, "2026-12-01T10:00:00.000+00:00");
    assert_eq!(st.checked_at, 1_800_000_000.0);
    let first = &t.requests()[0];
    assert_eq!(first.url, "https://api.scryfall.com/bulk-data/oracle-cards");
    assert_eq!(first.header("User-Agent"), Some("EndstepDesktop/1.0"));
    assert_eq!(first.header("Accept"), Some("application/json"));
    assert!(t.requests().iter().all(|r| r.header("Cookie").is_none()));
}

#[tokio::test]
async fn non_dovuto() {
    let (d, t, c) = setup("upd-skip");
    update(&d, &t, &c, false).await;
    let n = t.requests().len();
    c.advance(6.0 * 86400.0);
    assert_eq!(update(&d, &t, &c, true).await, UpdateOutcome::Skipped);
    assert_eq!(t.requests().len(), n);
}

#[tokio::test]
async fn senza_catalogo_controlla_comunque() {
    let (d, t, c) = setup("upd-nocat");
    update(&d, &t, &c, false).await;
    std::fs::remove_file(d.cards_path()).unwrap();
    assert_eq!(update(&d, &t, &c, false).await, UpdateOutcome::Updated);
    assert_eq!(file_requests(&t), 2);
}

#[tokio::test]
async fn stesso_updated_at() {
    let (d, t, c) = setup("upd-same");
    update(&d, &t, &c, false).await;
    c.advance(8.0 * 86400.0);
    assert_eq!(update(&d, &t, &c, true).await, UpdateOutcome::UpToDate);
    assert_eq!(file_requests(&t), 1);
    assert_eq!(state(&d).checked_at, 1_800_000_000.0 + 8.0 * 86400.0);
}

#[tokio::test]
async fn nuovo_updated_at() {
    let (d, t, c) = setup("upd-new");
    update(&d, &t, &c, false).await;
    c.advance(8.0 * 86400.0);
    t.route(API, meta("2026-12-09T10:00:00.000+00:00", "https://data.scryfall.io/oracle-cards/x.json"));
    // la coda del FakeTransport: la prima risposta è già stata consumata, la nuova è in testa
    t.routes.lock().unwrap().get_mut(API).unwrap().pop_front();
    assert_eq!(update(&d, &t, &c, true).await, UpdateOutcome::Updated);
    assert_eq!(state(&d).updated_at, "2026-12-09T10:00:00.000+00:00");
}

#[tokio::test]
async fn scaricamento_rotto() {
    let (d, t, c) = setup("upd-broken");
    update(&d, &t, &c, false).await;
    let before = std::fs::read(d.state_path()).unwrap();
    c.advance(8.0 * 86400.0);
    {
        let mut r = t.routes.lock().unwrap();
        r.get_mut(API).unwrap().clear();
        r.get_mut(FILE).unwrap().clear();
    }
    t.route(API, meta("2026-12-09T10:00:00.000+00:00", "https://data.scryfall.io/oracle-cards/x.json"));
    let full = fixture_bytes("scryfall/oracle_cards_sample.json");
    t.route(FILE, bulk(full[..full.len() / 2].to_vec()));
    assert!(matches!(update(&d, &t, &c, true).await, UpdateOutcome::Failed(_)));
    assert_eq!(Catalog::load(&d.cards_path()).unwrap().cards.len(), 8);
    assert!(!d.bulk_path().exists());
    assert!(!d.dir.join("cards.json.gz.tmp").exists());
    assert_eq!(std::fs::read(d.state_path()).unwrap(), before);
}

#[tokio::test]
async fn host_non_ammesso() {
    for uri in ["https://evil.example/oracle-cards/x.json", "http://data.scryfall.io/oracle-cards/x.json"] {
        let t = FakeTransport::default();
        t.route(API, meta("2026-12-01T10:00:00.000+00:00", uri));
        t.route(FILE, bulk(fixture_bytes("scryfall/oracle_cards_sample.json")));
        let d = CatalogDir { dir: tmp_dir("upd-host") };
        assert!(matches!(update(&d, &t, &FakeClock::new(0.0), false).await, UpdateOutcome::Failed(_)), "{uri}");
        assert_eq!(file_requests(&t), 0, "{uri}");
        assert!(!d.cards_path().exists());
    }
}

#[tokio::test]
async fn rete_giu() {
    let t = FakeTransport::default();
    t.route(API, FakeReply::Network);
    let d = CatalogDir { dir: tmp_dir("upd-net") };
    assert!(matches!(update(&d, &t, &FakeClock::new(0.0), false).await, UpdateOutcome::Failed(_)));
    assert!(!d.state_path().exists());
}

#[tokio::test]
async fn stato_404() {
    let t = FakeTransport::default();
    t.route(API, meta("2026-12-01T10:00:00.000+00:00", "https://data.scryfall.io/oracle-cards/x.json"));
    t.route(FILE, json_reply(404, "{}"));
    let d = CatalogDir { dir: tmp_dir("upd-404") };
    assert!(matches!(update(&d, &t, &FakeClock::new(0.0), false).await, UpdateOutcome::Failed(_)));
    assert!(!d.cards_path().exists());
    assert!(!d.bulk_path().exists());
}

#[tokio::test]
async fn risposta_api_senza_campi() {
    let t = FakeTransport::default();
    t.route(API, json_reply(200, r#"{"object":"error"}"#));
    let d = CatalogDir { dir: tmp_dir("upd-badapi") };
    assert!(matches!(update(&d, &t, &FakeClock::new(0.0), false).await, UpdateOutcome::Failed(_)));
}

#[tokio::test]
async fn jsonl_download_uri() {
    let t = FakeTransport::default();
    t.route(
        API,
        json_reply(
            200,
            r#"{"object":"bulk_data","updated_at":"2026-12-30T10:02:02.889+00:00","jsonl_download_uri":"https://data.scryfall.io/oracle-cards/x.jsonl.gz"}"#,
        ),
    );
    let v: serde_json::Value = serde_json::from_slice(&fixture_bytes("scryfall/oracle_cards_sample.json")).unwrap();
    let lines: String = v.as_array().unwrap().iter().map(|c| serde_json::to_string(c).unwrap() + "\n").collect();
    let mut enc = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast());
    std::io::Write::write_all(&mut enc, lines.as_bytes()).unwrap();
    t.route("/oracle-cards/x.jsonl.gz", bulk(enc.finish().unwrap()));
    let d = CatalogDir { dir: tmp_dir("upd-jsonl") };
    assert_eq!(update(&d, &t, &FakeClock::new(0.0), false).await, UpdateOutcome::Updated);
    assert_eq!(Catalog::load(&d.cards_path()).unwrap().cards.len(), 8);
}

#[tokio::test]
async fn catalogo_vuoto_rifiutato() {
    for body in [&b"[]"[..], &br#"{"object":"error","status":500}"#[..]] {
        let t = FakeTransport::default();
        t.route(API, meta("2026-12-01T10:00:00.000+00:00", "https://data.scryfall.io/oracle-cards/x.json"));
        t.route(FILE, bulk(body.to_vec()));
        let d = CatalogDir { dir: tmp_dir("upd-empty") };
        assert!(matches!(update(&d, &t, &FakeClock::new(0.0), false).await, UpdateOutcome::Failed(_)));
        assert!(!d.cards_path().exists());
        assert!(!d.state_path().exists());
    }
}
