use endstep_core::redact;
use serde_json::json;

#[test]
fn redacts_move_ticket() {
    let out = redact::value(&json!({"type": "MOVE", "ticket": "est1.abc.def", "host": "c1.endstep.cc"}));
    assert_eq!(out["ticket"], json!("<redacted>"));
    assert_eq!(out["host"], json!("c1.endstep.cc"));
}

#[test]
fn redacts_nested_bearer() {
    let out = redact::value(&json!({"cellCredential": {"bearer": "ecb1.x.y"}}));
    assert_eq!(out["cellCredential"]["bearer"], json!("<redacted>"));
}

#[test]
fn redacts_token_strings_anywhere() {
    assert_eq!(redact::value(&json!(["ecb1.a.b"]))[0], json!("<redacted>"));
}

#[test]
fn redacts_url_ticket() {
    assert_eq!(redact::url("wss://c1.endstep.cc/ws?mv=1&ticket=abc&gw=c1"), "wss://c1.endstep.cc/ws?mv=1&ticket=…&gw=c1");
}

#[test]
fn redacts_session_tokens() {
    let out = redact::value(&json!({"access_token": "a", "refresh_token": "b", "token": "c",
        "accessToken": "d", "refreshToken": "e", "ok": "f"}));
    for k in ["access_token", "refresh_token", "token", "accessToken", "refreshToken"] {
        assert_eq!(out[k], json!(redact::MARK), "{k}");
    }
    assert_eq!(out["ok"], json!("f"));
}

#[test]
fn keeps_normal_values() {
    let data = json!({"name": "Mario", "count": 3, "tags": ["a", "b"]});
    assert_eq!(redact::value(&data), data);
}

#[test]
fn redacts_all_secret_keys() {
    for k in ["ticket", "bearer", "socketTicket", "password", "turnstileToken", "cookie", "Cookie", "Set-Cookie", "Authorization"] {
        let out = redact::value(&json!({k: "valore"}));
        assert_eq!(out[k], json!("<redacted>"), "chiave {k}");
    }
}

#[test]
fn redacts_keys_case_insensitive() {
    let out = redact::value(&json!({"Ticket": "x", "BEARER": "y", "Set-Cookie": "z", "authorization": "w"}));
    for k in ["Ticket", "BEARER", "Set-Cookie", "authorization"] {
        assert_eq!(out[k], json!("<redacted>"));
    }
}

#[test]
fn redacts_token_inside_string() {
    assert_eq!(redact::value(&json!("Bearer ecb1.x.y")), json!("Bearer <redacted>"));
}

#[test]
fn redacts_header_lines() {
    assert_eq!(redact::text("Cookie: sid=abc"), "Cookie: <redacted>");
    assert_eq!(redact::text("User-Agent: X"), "User-Agent: X");
    assert_eq!(redact::text("a\n  set-cookie : x=1\nb"), "a\n  set-cookie : <redacted>\nb");
}

#[test]
fn redacts_reauth_ok_payload() {
    let out = redact::value(&json!({"type": "REAUTH_OK", "cellCredential": {"bearer": "ecb1.x.y", "expiresAt": 123}}));
    assert_eq!(out["type"], json!("REAUTH_OK"));
    assert_eq!(out["cellCredential"]["bearer"], json!("<redacted>"));
    assert_eq!(out["cellCredential"]["expiresAt"], json!(123));
}

#[test]
fn redacts_invite_code_keys() {
    let out = redact::value(&json!({"invite_code": "9D8E0GAT", "inviteCode": "ABCD1234", "name": "Recon"}));
    assert_eq!(out["invite_code"], json!(redact::MARK));
    assert_eq!(out["inviteCode"], json!(redact::MARK));
    assert_eq!(out["name"], json!("Recon"));
}

#[test]
fn redacts_by_code_path_segment() {
    assert_eq!(redact::text("POST cell:/api/lobbies/by-code/9D8E0GAT/join -> 200"),
        format!("POST cell:/api/lobbies/by-code/{}/join -> 200", redact::MARK));
    assert_eq!(redact::url("https://c1.endstep.cc/api/lobbies/by-code/ABCD1234/join"),
        format!("https://c1.endstep.cc/api/lobbies/by-code/{}/join", redact::MARK));
}

#[test]
fn redacts_join_link() {
    assert_eq!(redact::text("https://endstep.cc/join/ABCD1234"), format!("https://endstep.cc/join/{}", redact::MARK));
}

#[test]
fn code_longer_than_16_is_not_a_code() {
    // Come il lookahead di redact.gd: 17 caratteri alfanumerici di fila non sono un codice.
    assert_eq!(redact::text("/join/ABCDEFGHIJKLMNOPQ"), "/join/ABCDEFGHIJKLMNOPQ");
    assert_eq!(redact::text("/join/abc"), "/join/abc");
}
