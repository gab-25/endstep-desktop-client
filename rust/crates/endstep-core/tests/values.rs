use endstep_core::protocol::values::{to_int, to_str};
use serde_json::{Value, json};

#[test]
fn to_int_like_card_gd() {
    assert_eq!(to_int(&json!(3), 0), 3);
    assert_eq!(to_int(&json!(3.9), 0), 3);
    assert_eq!(to_int(&json!("12"), 0), 12);
    assert_eq!(to_int(&json!("-4"), 0), -4);
    assert_eq!(to_int(&json!("x"), 7), 7);
    assert_eq!(to_int(&json!(true), 7), 7);
    assert_eq!(to_int(&Value::Null, 5), 5);
}

#[test]
fn to_str_like_card_gd() {
    assert_eq!(to_str(&Value::Null), "");
    assert_eq!(to_str(&json!("a")), "a");
    assert_eq!(to_str(&json!(12)), "12");
    assert_eq!(to_str(&json!(2.5)), "2.5");
    assert_eq!(to_str(&json!(true)), "true");
}
