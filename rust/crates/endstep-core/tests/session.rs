use endstep_core::services::session::{LoginError, classify_login, reauth_wait, user_from};
use serde_json::json;

#[test]
fn classify_login_errors() {
    assert_eq!(classify_login("network", 0, &json!(null)), LoginError::Network);
    assert_eq!(classify_login("http", 401, &json!({"error": "x"})), LoginError::Wrong);
    assert_eq!(classify_login("http", 403, &json!({"banned": true, "reason": "  spam  "})), LoginError::Banned("spam".into()));
    assert_eq!(classify_login("http", 403, &json!({"banned": true})), LoginError::Banned(String::new()));
    assert_eq!(classify_login("http", 403, &json!({"error": "Forbidden"})), LoginError::Other, "403 generico non è un ban");
    assert_eq!(classify_login("http", 403, &json!({"banned": false})), LoginError::Other);
    assert_eq!(classify_login("http", 403, &json!({"x": [{"html": "<div class=\"ban-notice\">"}]})), LoginError::Banned(String::new()));
    assert_eq!(classify_login("http", 403, &json!("…ban-notice…")), LoginError::Banned(String::new()));
    assert_eq!(classify_login("http", 500, &json!({})), LoginError::Other);
    assert_eq!(classify_login("bad_json", 200, &json!(null)), LoginError::Other);
}

#[test]
fn user_from_response() {
    assert_eq!(user_from(true, &json!({"user": {"id": 1}})), Some(json!({"id": 1})));
    assert_eq!(user_from(false, &json!({"user": {"id": 1}})), None);
    assert_eq!(user_from(true, &json!({"user": "x"})), None);
    assert_eq!(user_from(true, &json!([])), None);
}

#[test]
fn reauth_waits() {
    let b = [2.0, 5.0, 15.0];
    assert_eq!(reauth_wait(&b, 0), 2.0);
    assert_eq!(reauth_wait(&b, 2), 15.0);
    assert_eq!(reauth_wait(&b, 9), 15.0);
    assert_eq!(reauth_wait(&[], 3), 0.0);
}
