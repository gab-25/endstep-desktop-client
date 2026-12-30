use endstep_core::protocol::messages;
use serde_json::json;

#[test]
fn decode_rejects_bad_envelopes() {
    for t in ["[1,2]", "non json", r#"{"payload":{}}"#, r#"{"type":5}"#, r#"{"type":"X","payload":[1]}"#, r#"{"type":"X","payload":"s"}"#] {
        assert_eq!(messages::decode(t), json!({}), "{t}");
    }
}

#[test]
fn decode_truncated_json_returns_empty() {
    assert_eq!(messages::decode(r#"{"type":"GAME_STATE","payload":{"x":"#), json!({}));
}

#[test]
fn decode_defaults_missing_payload() {
    assert_eq!(messages::decode(r#"{"type":"PING"}"#), json!({"type": "PING", "payload": {}}));
}

#[test]
fn decode_accepts_valid() {
    let d = messages::decode(r#"{"type":"PING","payload":{"n":3.0},"timestamp":9}"#);
    assert_eq!(d["payload"]["n"], json!(3));
    assert_eq!(d["timestamp"], json!(9));
}

#[test]
fn encode_and_builders() {
    assert_eq!(serde_json::from_str::<serde_json::Value>(&messages::encode("VIEW", &json!({"view": "x"}))).unwrap(),
        json!({"type": "VIEW", "payload": {"view": "x"}}));
    assert_eq!(messages::hello(&json!({})), json!({"type": "HELLO", "payload": {"resume": {}}}));
    let m = messages::game_attach("m1");
    assert_eq!(messages::decode(&messages::to_wire(&m)), m);
    assert_eq!(messages::attach("t", -1)["payload"], json!({"ticket": "t"}));
    assert_eq!(messages::attach("t", 7)["payload"]["sinceSeq"], json!(7));
    assert_eq!(messages::lists_interest(&json!(["a"])), json!({"type": "LISTS_INTEREST", "payload": {"lists": ["a"]}}));
    assert_eq!(messages::view("play"), json!({"type": "VIEW", "payload": {"view": "play"}}));
}

#[test]
fn game_action_keeps_action_type() {
    let m = messages::game_action("m1", &json!({"type": "PASS_PRIORITY"}), 25);
    assert_eq!(m["type"], json!("GAME_ACTION"));
    let p = &m["payload"];
    assert_eq!(p["type"], json!("PASS_PRIORITY"));
    assert_eq!(p["matchId"], json!("m1"));
    assert_eq!(p["promptVersion"], json!(25));
    assert_eq!(p["actionId"].as_str().unwrap().len(), 36);
    let m2 = messages::game_action("m1", &json!({"type": "X"}), -1);
    assert_ne!(m2["payload"]["actionId"], p["actionId"]);
    assert!(m2["payload"].get("promptVersion").is_none());
}

#[test]
fn uuid_v4_shape() {
    let u = messages::uuid_v4();
    assert_eq!(u.len(), 36);
    assert_eq!(&u[14..15], "4");
    assert!(matches!(&u[19..20], "8" | "9" | "a" | "b"));
}

#[test]
fn log_summary_keeps_only_identifiers() {
    let m = json!({"type": "ATTACH", "matchId": "m1", "seq": 3, "payload": {"matchId": "m1", "fromSeq": 1, "headSeq": 3,
        "frames": [{"x": "SEGRETO"}], "matchScore": {"isMatchOver": true}, "nested": {"a": 1}}});
    assert_eq!(messages::log_summary(&m), json!({"matchId": "m1", "seq": 3, "fromSeq": 1, "headSeq": 3, "frames": 1, "isMatchOver": true}));
}

#[test]
fn error_payload_reduced() {
    assert_eq!(messages::log_data(&json!({"type": "ERROR", "payload": {"code": "bad", "message": "m", "x": 1}})),
        json!({"code": "bad", "message": "m"}));
    assert_eq!(messages::log_data(&json!({"type": "ERROR", "payload": "testo"})), json!({"message": "testo"}));
}
