mod support;

use endstep_core::services::card_catalog::{DiskIndex, InfoFile, batch_path, front_face, parse_batch, url_allowed};
use serde_json::json;

#[test]
fn canonical_batch_path() {
    let names = vec!["Lightning Bolt".to_string(), "Ach! Hans, Run! (x)".to_string(), "Lightning Bolt".into(), "Urza's Saga".into()];
    assert_eq!(batch_path(&names), "/api/public/v1/cards/batch?name=Ach!%20Hans%2C%20Run!%20(x)&name=Lightning%20Bolt&name=Urza%27s%20Saga");
}

#[test]
fn batch_answers() {
    let a = parse_batch(true, &json!({"cards": [{"name": "A", "card": {"name": "A", "cmc": 1}}, {"card": {"name": "B"}}, {"name": "C"}, 3]}));
    assert!(a.answered);
    assert_eq!(a.found.iter().map(|(n, _)| n.as_str()).collect::<Vec<_>>(), vec!["A", "B"]);
    let b = parse_batch(true, &json!({"x": 1}));
    assert!(!b.answered && b.unexpected);
    let c = parse_batch(false, &json!({"cards": []}));
    assert!(!c.answered && !c.unexpected);
}

#[test]
fn front_faces() {
    assert_eq!(front_face("Fire // Ice").as_deref(), Some("Fire"));
    assert_eq!(front_face(" // Ice"), None);
    assert_eq!(front_face("Fire"), None);
}

#[test]
fn urls() {
    let hosts = vec!["cards.scryfall.io".to_string()];
    assert!(url_allowed("https://cards.scryfall.io/normal/x.jpg", &hosts, true));
    assert!(!url_allowed("http://cards.scryfall.io/x.jpg", &hosts, true));
    assert!(url_allowed("http://cards.scryfall.io/x.jpg", &hosts, false));
    assert!(!url_allowed("https://evil@cards.scryfall.io/x", &hosts, true));
    assert!(!url_allowed("https://cards.scryfall.io.evil/x", &hosts, true));
    assert!(!url_allowed("ftp://cards.scryfall.io/x", &hosts, true));
}

#[test]
fn info_file_roundtrip_and_ttl() {
    let dir = support::tmp_dir("catalog-info");
    let f = InfoFile { path: dir.join("cards_info.json"), ttl: 100.0 };
    f.save(&[("A".into(), json!({"cmc": 1}), 1000.0), ("Old".into(), json!({}), 800.0)], 1050.0);
    let back = f.load(1060.0);
    assert_eq!(back, vec![("A".to_string(), json!({"cmc": 1}), 1000.0)], "le voci scadute non si scrivono");
    assert!(f.load(1200.0).is_empty(), "scadute alla lettura");
    std::fs::write(&f.path, r#"{"v":1,"cards":{"F":{"t":100000,"card":{}},"X":{"t":"no","card":{}}}}"#).unwrap();
    assert!(f.load(1060.0).is_empty(), "date nel futuro e tipi sbagliati scartati");
    std::fs::write(&f.path, r#"{"v":2,"cards":{}}"#).unwrap();
    assert!(f.load(1060.0).is_empty());
}

#[test]
fn disk_index_lru_and_persistence() {
    let dir = support::tmp_dir("catalog-disk");
    let mut idx = DiskIndex::open(&dir);
    idx.store("a.jpg", &[0u8; 40], 100);
    idx.store("b.jpg", &[0u8; 40], 100);
    idx.touch("a.jpg");
    idx.store("c.jpg", &[0u8; 40], 100);
    assert!(dir.join("a.jpg").exists());
    assert!(!dir.join("b.jpg").exists(), "la meno usata esce");
    assert!(dir.join("c.jpg").exists());
    assert_eq!(idx.total(), 80);
    idx.save();
    let again = DiskIndex::open(&dir);
    assert_eq!(again.total(), 80);
    assert!(again.entry("a.jpg").unwrap().0 > 0);
    assert!(again.entry("b.jpg").is_none());
    let mut big = DiskIndex::open(&dir);
    big.store("huge.jpg", &[0u8; 500], 100);
    assert!(dir.join("huge.jpg").exists(), "il file appena scritto non si elimina");
}
