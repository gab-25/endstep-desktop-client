use endstep_core::protocol::patch;
use serde_json::json;

#[test]
fn set_replaces_value() {
    assert_eq!(patch::apply(&json!(3), &json!({"s": 5})), json!(5));
}

#[test]
fn object_merges_and_keeps_untouched_keys() {
    assert_eq!(patch::apply(&json!({"a": 1, "b": 2}), &json!({"o": {"b": {"s": 3}}})), json!({"a": 1, "b": 3}));
}

#[test]
fn object_deletes_keys() {
    assert_eq!(patch::apply(&json!({"a": 1, "b": 2}), &json!({"o": {}, "d": ["a"]})), json!({"b": 2}));
}

#[test]
fn array_reuses_by_id_and_patches() {
    let prev = json!([{"id": "0", "life": 20}, {"id": "1", "life": 20}]);
    let p = json!({"a": [{"id": "1", "p": {"o": {"life": {"s": 17}}}}, {"id": "0"}]});
    assert_eq!(patch::apply(&prev, &p), json!([{"id": "1", "life": 17}, {"id": "0", "life": 20}]));
}

#[test]
fn array_ids_distinguish_string_and_int() {
    let prev = json!([{"id": 1, "x": "int"}, {"id": "1", "x": "str"}]);
    assert_eq!(patch::apply(&prev, &json!({"a": [{"id": 1}]})), json!([{"id": 1, "x": "int"}]));
}

#[test]
fn array_inserts_values() {
    assert_eq!(patch::apply(&json!([]), &json!({"a": [{"v": {"id": 9}}]})), json!([{"id": 9}]));
}

#[test]
fn object_on_non_object_starts_empty() {
    assert_eq!(patch::apply(&json!(null), &json!({"o": {"x": {"s": 1}}})), json!({"x": 1}));
}
