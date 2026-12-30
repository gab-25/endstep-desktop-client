use endstep_core::json;
use serde_json::json;

#[test]
fn integral_floats_become_int() {
    let d = json::parse(r#"{"id": 1000000006, "x": [1, 2.5], "f": 3.0}"#).unwrap();
    assert!(d["id"].is_i64());
    assert_eq!(d["id"], json!(1000000006));
    assert!(d["x"][0].is_i64());
    assert!(d["x"][1].is_f64());
    assert_eq!(d["x"][1], json!(2.5));
    assert!(d["f"].is_i64());
    assert_eq!(d["f"], json!(3));
}

#[test]
fn integral_floats_beyond_2_pow_53_stay_float() {
    let d = json::parse("[18014398509481984.0]").unwrap();
    assert!(d[0].is_f64());
}

#[test]
fn invalid_returns_null() {
    assert_eq!(json::parse(r#"{"a":"#), None);
}

#[test]
fn stringify_sorts_keys_like_godot() {
    let v = json!({"username": "gab", "password": "pw", "nested": {"b": 1, "a": [{"z": 1, "y": 2}]}});
    assert_eq!(json::stringify(&v), r#"{"nested":{"a":[{"y":2,"z":1}],"b":1},"password":"pw","username":"gab"}"#);
}
