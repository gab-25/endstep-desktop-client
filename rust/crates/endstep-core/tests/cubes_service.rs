mod support;

use endstep_core::services::cubes::{cube_fields, cube_meta, cube_to_deck, cubecobra_id, diff_fields, import_body, new_cube_body};
use endstep_core::services::decks::{PUT_FIELDS, diff};
use serde_json::{Value, json};
use support::fixture;

fn fx(name: &str) -> Value {
    serde_json::from_str(&fixture(&format!("cube/{name}.json"))).unwrap()
}

#[test]
fn dettaglio_come_deck() {
    let mut detail = fx("cube_detail")["response"].clone();
    detail["cards"] = json!([{"name": "Lightning Bolt", "count": 2}, {"name": "Counterspell", "count": 1}]);
    let d = cube_to_deck(&detail);
    assert_eq!(d["format"], "cube");
    assert_eq!(d["formatId"], Value::Null);
    assert_eq!(d["sideboard"], json!([]));
    assert_eq!(d["commanders"], json!([]));
    assert_eq!(d["companion"], Value::Null);
    assert_eq!(d["cards"][0], json!({"name": "Lightning Bolt", "quantity": 2}));
    assert_eq!(d["source"], "manual");
    assert_eq!(d["id"], detail["id"]);
}

#[test]
fn voce_elenco() {
    let item = fx("cubes_list")["response"][0].clone();
    let d = cube_to_deck(&item);
    assert!(d.get("cards").is_none());
    assert_eq!(d["cardCount"], item["cardCount"]);
    assert_eq!(d["folderId"], item["folderId"]);
    assert_eq!(d["format"], "cube");
}

#[test]
fn campi_del_salvataggio() {
    let payload = json!({"name": "My cube", "format": "cube", "formatId": null, "sideboard": [{"name": "X", "quantity": 1}],
        "commanders": [], "companion": null, "folderId": "f",
        "cards": [{"name": "Lightning Bolt", "quantity": 2}, {"name": "Counterspell", "quantity": 1, "setCode": "ME2", "collectorNumber": "45"}]});
    let f = cube_fields(&payload);
    assert_eq!(f, json!({"name": "My cube", "cards": [{"name": "Lightning Bolt", "count": 2}, {"name": "Counterspell", "count": 1}]}));
    let mut with_source = payload.clone();
    with_source["source"] = json!("cubecobra");
    with_source["cubecobraId"] = json!("thepaupercube");
    with_source["description"] = json!("d");
    let f = cube_fields(&with_source);
    assert_eq!(f["source"], "cubecobra");
    assert_eq!(f["cubecobraId"], "thepaupercube");
    assert_eq!(f["description"], "d");
    for k in ["format", "sideboard", "commanders", "companion", "folderId"] {
        assert!(f.get(k).is_none(), "{k}");
    }
}

#[test]
fn diff_solo_cambiati() {
    let base = json!({"name": "A", "cards": [{"name": "X", "count": 1}]});
    let want = json!({"name": "A", "cards": [{"name": "X", "count": 2}]});
    assert_eq!(diff_fields(&base, &want, &["name", "cards"]), json!({"cards": [{"name": "X", "count": 2}]}));
    assert_eq!(diff_fields(&json!({}), &want, &["name", "cards"]), want);
    let d1 = json!({"name": "Burn", "format": "constructed", "formatId": null, "cards": [], "sideboard": [], "commanders": [], "companion": null});
    let mut d2 = d1.clone();
    d2["formatId"] = json!("Modern");
    assert_eq!(diff(&d1, &d2), json!({"format": "constructed", "formatId": "Modern"}));
    assert_eq!(PUT_FIELDS.len(), 7);
}

#[test]
fn nuovo_cube() {
    assert_eq!(new_cube_body(None), fx("cube_create")["request"]);
    assert_eq!(new_cube_body(Some("f1"))["folderId"], "f1");
}

#[test]
fn id_cube_cobra() {
    for (t, id) in [
        ("https://cubecobra.com/cube/overview/thepaupercube", "thepaupercube"),
        ("https://cubecobra.com/cube/list/abc-12", "abc-12"),
        ("cubecobra.com/cube/playtest/xyz_9?x=1", "xyz_9"),
        ("  thepaupercube ", "thepaupercube"),
    ] {
        assert_eq!(cubecobra_id(t), Some(id.to_string()), "{t}");
    }
    for t in ["https://example.com/x", "", "a b"] {
        assert_eq!(cubecobra_id(t), None, "{t}");
    }
}

#[test]
fn corpo_import() {
    assert_eq!(import_body("thepaupercube"), fx("cube_import_cubecobra")["request"]);
}

#[test]
fn meta() {
    assert_eq!(cube_meta(1, "manual", ""), ("1 card · Made here".to_string(), String::new()));
    assert_eq!(cube_meta(360, "cubecobra", "abc"), ("360 cards · Imported from Cube Cobra".to_string(), "abc".to_string()));
}
