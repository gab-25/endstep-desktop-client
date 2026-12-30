mod support;

use endstep_core::catalog::{Catalog, CatalogCard, CatalogError, convert_bulk};
use std::io::Write;
use support::{fixture_bytes, fixture_path, tmp_dir};

fn converted(name: &str) -> Catalog {
    let d = tmp_dir(name);
    let dest = d.join("cards.json.gz");
    convert_bulk(&fixture_path("scryfall/oracle_cards_sample.json"), &dest).expect("convert");
    Catalog::load(&dest).expect("load")
}

fn card<'a>(c: &'a Catalog, name: &str) -> &'a CatalogCard {
    c.cards.iter().find(|k| k.name == name).unwrap_or_else(|| panic!("{name} assente"))
}

#[test]
fn converte_e_scarta() {
    let d = tmp_dir("cat-conv");
    let dest = d.join("cards.json.gz");
    let n = convert_bulk(&fixture_path("scryfall/oracle_cards_sample.json"), &dest).unwrap();
    assert_eq!(n, 8);
    let c = Catalog::load(&dest).unwrap();
    assert_eq!(c.cards.len(), 8);
    for bad in ["Goblin", "A-Lightning Bolt"] {
        assert!(c.cards.iter().all(|k| k.name != bad), "{bad}");
    }
    assert_eq!(c.cards.iter().filter(|k| k.name == "Lightning Bolt").count(), 1);
}

#[test]
fn due_facce() {
    let c = converted("cat-dfc");
    let k = card(&c, "Delver of Secrets");
    for n in ["delver of secrets // insectile aberration", "delver of secrets", "insectile aberration"] {
        assert!(k.names.iter().any(|x| x == n), "{n}");
    }
    assert!(k.types.iter().any(|t| t.contains("creature — human insect")));
    assert!(k.text.contains("flying"));
    assert_eq!(k.colors, "U");
}

#[test]
fn split() {
    let c = converted("cat-split");
    let k = card(&c, "Fire");
    assert_eq!(k.colors, "UR");
    assert_eq!(k.cmc, 4.0);
    assert!(k.text.contains("draw a card"));
}

#[test]
fn legalita() {
    let c = converted("cat-leg");
    assert_eq!(card(&c, "Black Lotus").legal, vec!["vintage".to_string()]);
    assert!(!card(&c, "Lightning Bolt").legal.iter().any(|f| f == "pioneer"));
    assert!(card(&c, "Lightning Bolt").legal.iter().any(|f| f == "modern"));
}

#[test]
fn gzip_in_ingresso() {
    let d = tmp_dir("cat-gz");
    let src = d.join("bulk.json.gz");
    let mut enc = flate2::write::GzEncoder::new(std::fs::File::create(&src).unwrap(), flate2::Compression::fast());
    enc.write_all(&fixture_bytes("scryfall/oracle_cards_sample.json")).unwrap();
    enc.finish().unwrap();
    let dest = d.join("cards.json.gz");
    assert_eq!(convert_bulk(&src, &dest).unwrap(), 8);
    assert_eq!(Catalog::load(&dest).unwrap(), converted("cat-gz-ref"));
}

#[test]
fn bulk_rotto() {
    let d = tmp_dir("cat-broken");
    let src = d.join("bulk.json");
    let full = fixture_bytes("scryfall/oracle_cards_sample.json");
    std::fs::write(&src, &full[..full.len() / 2]).unwrap();
    let dest = d.join("cards.json.gz");
    assert!(convert_bulk(&src, &dest).is_err());
    assert!(!dest.exists());
    assert!(!d.join("cards.json.gz.tmp").exists());
}

#[test]
fn versione_diversa() {
    let d = tmp_dir("cat-ver");
    let p = d.join("cards.json.gz");
    let mut enc = flate2::write::GzEncoder::new(std::fs::File::create(&p).unwrap(), flate2::Compression::fast());
    enc.write_all(br#"{"version":2,"cards":[]}"#).unwrap();
    enc.finish().unwrap();
    assert!(matches!(Catalog::load(&p), Err(CatalogError::Format)));
    std::fs::write(&p, b"\x00\x01garbage bytes").unwrap();
    assert!(Catalog::load(&p).is_err());
    assert!(Catalog::load(&d.join("missing.gz")).is_err());
}

/// Il bulk JSON Lines (una carta per riga, gzip) che Scryfall pubblica come `jsonl_download_uri`.
fn jsonl_of_fixture() -> Vec<u8> {
    let v: serde_json::Value = serde_json::from_slice(&fixture_bytes("scryfall/oracle_cards_sample.json")).unwrap();
    let mut out = String::new();
    for c in v.as_array().unwrap() {
        out.push_str(&serde_json::to_string(c).unwrap());
        out.push('\n');
    }
    out.into_bytes()
}

#[test]
fn jsonl_gzip() {
    let d = tmp_dir("cat-jsonl");
    let src = d.join("bulk.jsonl.gz");
    let mut enc = flate2::write::GzEncoder::new(std::fs::File::create(&src).unwrap(), flate2::Compression::fast());
    enc.write_all(&jsonl_of_fixture()).unwrap();
    enc.finish().unwrap();
    let dest = d.join("cards.json.gz");
    assert_eq!(convert_bulk(&src, &dest).unwrap(), 8);
    assert_eq!(Catalog::load(&dest).unwrap(), converted("cat-jsonl-ref"));
}

#[test]
fn jsonl_troncato() {
    let d = tmp_dir("cat-jsonl-broken");
    let src = d.join("bulk.jsonl");
    let full = jsonl_of_fixture();
    std::fs::write(&src, &full[..full.len() / 2]).unwrap();
    let dest = d.join("cards.json.gz");
    assert!(convert_bulk(&src, &dest).is_err());
    assert!(!dest.exists());
}
