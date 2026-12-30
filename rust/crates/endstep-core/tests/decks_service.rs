use endstep_core::services::decks::{copy_name, diff, folder, put_fields, reorder_slots, subtree};
use serde_json::json;

#[test]
fn put_fields_and_diff() {
    let payload = json!({"name": "Burn", "format": "constructed", "cards": [], "sideboard": [], "commanders": [], "companion": null, "folderId": "f"});
    let p = put_fields(&payload);
    assert_eq!(p, json!({"name": "Burn", "format": "constructed", "formatId": null, "cards": [], "sideboard": [], "commanders": [], "companion": null}));
    assert_eq!(diff(&json!({}), &p), p, "senza base: tutti i campi");
    let mut want = p.clone();
    want["name"] = json!("Burn 2");
    assert_eq!(diff(&p, &want), json!({"name": "Burn 2"}));
    want["formatId"] = json!("Pauper");
    assert_eq!(diff(&p, &want), json!({"name": "Burn 2", "format": "constructed", "formatId": "Pauper"}), "format e formatId insieme");
    let reordered = json!({"cards": [{"quantity": 1, "name": "A"}]});
    let base = json!({"cards": [{"name": "A", "quantity": 1}]});
    assert!(diff(&put_fields(&base), &put_fields(&reordered)).as_object().unwrap().is_empty(), "l'ordine delle chiavi non conta");
}

#[test]
fn copy_names() {
    assert_eq!(copy_name("Burn", &[]), "Burn (copy)");
    assert_eq!(copy_name("Burn", &["Burn (copy)".into()]), "Burn (copy 2)");
    assert_eq!(copy_name("Burn (copy 2)", &["Burn (copy)".into(), "Burn (copy 2)".into()]), "Burn (copy 3)");
}

#[test]
fn folders_and_subtree() {
    assert_eq!(folder(&json!({"id": 3, "name": "A", "parentId": null})), json!({"id": "3", "name": "A", "parent_id": ""}));
    let fl = vec![
        json!({"id": "a", "parent_id": ""}), json!({"id": "b", "parent_id": "a"}),
        json!({"id": "c", "parent_id": "b"}), json!({"id": "d", "parent_id": ""}),
    ];
    let mut s: Vec<String> = subtree(&fl, "a").into_iter().collect();
    s.sort();
    assert_eq!(s, vec!["a", "b", "c"]);
}

#[test]
fn reorder() {
    let ids: Vec<String> = ["x", "a", "y", "b", "c"].iter().map(|s| s.to_string()).collect();
    let order: Vec<String> = ["c", "a", "zz", "b"].iter().map(|s| s.to_string()).collect();
    assert_eq!(reorder_slots(&ids, &order), vec![0, 4, 2, 1, 3]);
}
