mod support;

use endstep_core::net::client::JarCell;
use endstep_core::net::cookie_jar::CookieJar;
use endstep_core::net::socket::{Action, EndstepSocket, SocketConfig, SocketEvent, parse_moved, valid_cell_host};
use serde_json::json;

const GW: &str = "https://endstep.cc";

fn config() -> SocketConfig {
    SocketConfig {
        base_url: GW.into(),
        ws_params: json!({"mv": 1, "pv": 1, "build": "b", "cap": "a,b", "gw": "c1"}),
        user_agent: "EndstepDesktop/9.9".into(),
        backoff: vec![0.1],
        ping_interval: 60.0,
        pong_timeout: 0.3,
        handshake_timeout: 5.0,
        long_backoff: 60.0,
        test_cell_hosts: Default::default(),
    }
}

fn sock() -> EndstepSocket {
    EndstepSocket::new(config())
}

fn opens(a: &[Action]) -> Vec<(u64, String)> {
    a.iter().filter_map(|x| if let Action::Open { peer, url, .. } = x { Some((*peer, url.clone())) } else { None }).collect()
}

fn sends(a: &[Action]) -> Vec<String> {
    a.iter().filter_map(|x| if let Action::Send { text, .. } = x { Some(text.clone()) } else { None }).collect()
}

fn emits(a: &[Action]) -> Vec<SocketEvent> {
    a.iter().filter_map(|x| if let Action::Emit(e) = x { Some(e.clone()) } else { None }).collect()
}

fn last_open(a: &[Action]) -> (u64, String) {
    opens(a).last().cloned().expect("apertura")
}

/// gateway → MOVE → cell → REAUTH_OK → HELLO_SNAPSHOT; restituisce il peer della cell.
fn to_ready(s: &mut EndstepSocket) -> u64 {
    let (gw, _) = last_open(&s.connect_gateway(Some(JarCell::new(CookieJar::default()))));
    let a = s.on_open(gw);
    assert_eq!(sends(&a), vec![r#"{"payload":{"resume":{}},"type":"HELLO"}"#]);
    let a = s.on_text(gw, &json!({"type": "MOVE", "payload": {"to": "c1", "cell": "c1", "host": "c1.endstep.cc", "ticket": "tk1"}}).to_string());
    let (cell, url) = last_open(&a);
    assert!(url.starts_with("wss://c1.endstep.cc/ws?"));
    assert!(url.contains("ticket=tk1"));
    s.on_open(cell);
    s.on_text(cell, &json!({"type": "REAUTH_OK", "payload": {"cellCredential": {"origin": "https://c1.endstep.cc", "bearer": "ecb1.test.token"}}}).to_string());
    let a = s.on_text(cell, r#"{"type":"HELLO_SNAPSHOT","payload":{}}"#);
    assert!(emits(&a).contains(&SocketEvent::ReadyChanged(true)));
    cell
}

#[test]
fn hello_move_reauth_ready() {
    let mut s = sock();
    to_ready(&mut s);
    assert_eq!(s.state(), "ready");
    assert_eq!(s.cell_bearer, "ecb1.test.token");
    assert_eq!(s.cell_origin, "https://c1.endstep.cc");
    assert!(s.last_url().contains("ticket=…"));
    assert!(!s.last_url().contains("tk1"));
}

#[test]
fn gateway_url_and_headers() {
    let mut s = sock();
    let jar = JarCell::new(CookieJar::default());
    jar.store_lines("https://endstep.cc/", &["Set-Cookie: sid=abc; Path=/".into()], 1.0, false);
    let a = s.connect_gateway(Some(jar));
    let Action::Open { url, headers, .. } = &a.iter().find(|x| matches!(x, Action::Open { .. })).unwrap() else { unreachable!() };
    assert_eq!(url, "wss://endstep.cc/ws?mv=1&pv=1&build=b&cap=a%2Cb&gw=c1");
    assert!(headers.contains(&("Origin".to_string(), GW.to_string())));
    assert!(headers.contains(&("User-Agent".to_string(), "EndstepDesktop/9.9".to_string())));
    assert!(headers.contains(&("Cookie".to_string(), "sid=abc".to_string())));
    let mut h = SocketConfig { base_url: "http://127.0.0.1:9000".into(), ..config() };
    h.ws_params = json!({});
    let mut s2 = EndstepSocket::new(h);
    assert_eq!(last_open(&s2.connect_gateway(None)).1, "ws://127.0.0.1:9000/ws?");
}

#[test]
fn reconnects_after_drop_with_backoff() {
    let mut s = sock();
    let cell = to_ready(&mut s);
    let a = s.on_closed(cell, 1006, "");
    assert!(emits(&a).contains(&SocketEvent::ReadyChanged(false)));
    assert_eq!(s.state(), "reconnecting");
    assert_eq!(s.cell_bearer, "");
    assert!(opens(&s.tick(0.05)).is_empty());
    let (_, url) = last_open(&s.tick(0.06));
    assert!(url.starts_with("wss://endstep.cc/ws"));
    assert_eq!(s.state(), "gateway");
}

#[test]
fn keepalive_ping_and_pong_timeout() {
    let mut s = SocketConfig { ping_interval: 0.2, ..config() }.into_socket();
    let cell = to_ready(&mut s);
    assert!(sends(&s.tick(0.1)).is_empty());
    assert_eq!(sends(&s.tick(0.11)), vec![r#"{"type":"PING"}"#]);
    assert!(sends(&s.tick(0.2)).is_empty(), "un solo PING in attesa");
    let a = s.tick(0.2);
    assert_eq!(s.state(), "reconnecting", "nessun PONG entro pong_timeout");
    assert!(a.contains(&Action::Drop { peer: cell }));
}

#[test]
fn any_message_counts_as_alive() {
    let mut s = SocketConfig { ping_interval: 0.2, ..config() }.into_socket();
    let cell = to_ready(&mut s);
    s.tick(0.21);
    s.tick(0.2);
    s.on_text(cell, r#"{"type":"LOBBY_LIST","payload":{}}"#);
    s.tick(0.15);
    assert_eq!(s.state(), "ready");
}

#[test]
fn close_does_not_reconnect() {
    let mut s = sock();
    to_ready(&mut s);
    s.close();
    assert_eq!(s.state(), "closed");
    assert!(opens(&s.tick(10.0)).is_empty());
}

#[test]
fn close_codes() {
    for (code, expect) in [(4401, "unauthorized"), (4426, "fatal"), (4403, "fatal")] {
        let mut s = sock();
        let cell = to_ready(&mut s);
        let a = s.on_closed(cell, code, "drop ecb1.x.y");
        assert_eq!(s.state(), "closed");
        match expect {
            "unauthorized" => assert!(emits(&a).contains(&SocketEvent::Unauthorized)),
            _ => assert!(emits(&a).contains(&SocketEvent::FatalClose { code, reason: "drop <redacted>".into() })),
        }
        assert!(opens(&s.tick(10.0)).is_empty());
    }
}

#[test]
fn close_4429_long_backoff() {
    let mut s = sock();
    let cell = to_ready(&mut s);
    s.on_closed(cell, 4429, "");
    assert_eq!(s.state(), "reconnecting");
    assert!(s.retry_wait() > 50.0);
    assert!(opens(&s.tick(0.5)).is_empty());
}

#[test]
fn handshake_timeout_retries() {
    let mut s = SocketConfig { handshake_timeout: 0.3, ..config() }.into_socket();
    let (gw, _) = last_open(&s.connect_gateway(None));
    s.on_open(gw);
    s.tick(0.31);
    assert_eq!(s.state(), "reconnecting");
    assert!(!opens(&s.tick(0.11)).is_empty());
}

#[test]
fn move_when_ready_clears_credentials() {
    let mut s = sock();
    let cell = to_ready(&mut s);
    let a = s.on_text(cell, &json!({"type": "MOVE", "payload": {"host": "c1.endstep.cc", "ticket": "tk2"}}).to_string());
    assert!(emits(&a).contains(&SocketEvent::ReadyChanged(false)));
    assert_eq!(s.cell_bearer, "");
    assert_eq!(s.state(), "cell");
}

#[test]
fn move_without_host_is_protocol_error() {
    let mut s = sock();
    let cell = to_ready(&mut s);
    let a = s.on_text(cell, r#"{"type":"MOVE","payload":{"ticket":"t"}}"#);
    assert!(emits(&a).contains(&SocketEvent::ProtocolError { r#where: "MOVE".into(), detail: "host o ticket mancante".into() }));
    assert_eq!(s.state(), "ready");
}

#[test]
fn send_only_when_ready() {
    let mut s = sock();
    assert!(s.send("X", &json!({})).is_none());
    let (gw, _) = last_open(&s.connect_gateway(None));
    s.on_open(gw);
    assert!(s.send("LISTS_INTEREST", &json!({"lists": []})).is_none(), "handshake in corso");
    let mut s = sock();
    to_ready(&mut s);
    let a = s.send("LISTS_INTEREST", &json!({"lists": []})).unwrap();
    assert_eq!(sends(&a), vec![r#"{"payload":{"lists":[]},"type":"LISTS_INTEREST"}"#]);
}

#[test]
fn invalid_json_emits_protocol_error() {
    let mut s = sock();
    let cell = to_ready(&mut s);
    let a = s.on_text(cell, "{not json");
    assert_eq!(emits(&a), vec![SocketEvent::ProtocolError { r#where: "decode".into(), detail: "JSON non valido o senza type".into() }]);
    assert_eq!(s.state(), "ready");
}

#[test]
fn unknown_type_and_envelope_forwarded() {
    let mut s = sock();
    let cell = to_ready(&mut s);
    let a = s.on_text(cell, r#"{"type":"BRAND_NEW","payload":{"x":1},"matchId":"m1"}"#);
    assert_eq!(emits(&a), vec![
        SocketEvent::Message { r#type: "BRAND_NEW".into(), payload: json!({"x": 1}) },
        SocketEvent::Envelope(json!({"type": "BRAND_NEW", "payload": {"x": 1}, "matchId": "m1"})),
    ]);
}

#[test]
fn close_4307_moved_reconnects_to_instance() {
    let mut s = SocketConfig { backoff: vec![30.0], ..config() }.into_socket();
    let (gw, url) = last_open(&s.connect_gateway(None));
    assert!(url.contains("gw=c1"));
    let (_, url) = last_open(&s.on_closed(gw, 4307, "MOVED:c7;cell=c7"));
    assert!(url.contains("gw=c7"), "{url}");
    assert_eq!(s.config.ws_params["gw"], json!("c1"), "la configurazione non cambia");
}

#[test]
fn too_many_moves_fall_back_to_backoff() {
    let mut s = sock();
    let (mut peer, _) = last_open(&s.connect_gateway(None));
    for _ in 0..5 {
        peer = last_open(&s.on_closed(peer, 4307, "MOVED:c7")).0;
    }
    s.on_closed(peer, 4307, "MOVED:c7");
    assert_eq!(s.state(), "reconnecting");
}

#[test]
fn move_uses_target_instance_as_gw() {
    let mut s = sock();
    let (gw, _) = last_open(&s.connect_gateway(None));
    let (_, url) = last_open(&s.on_text(gw, &json!({"type": "MOVE", "payload": {"to": "c9", "host": "c1.endstep.cc", "ticket": "t"}}).to_string()));
    assert!(url.contains("gw=c9"), "{url}");
    let mut s = sock();
    let (gw, _) = last_open(&s.connect_gateway(None));
    let (_, url) = last_open(&s.on_text(gw, &json!({"type": "MOVE", "payload": {"to": "bad gw!", "host": "c1.endstep.cc", "ticket": "t"}}).to_string()));
    assert!(url.contains("gw=c1"), "MOVE.to non valido: gw invariato");
}

#[test]
fn texts_of_dropped_peer_are_ignored() {
    let mut s = sock();
    let (gw, _) = last_open(&s.connect_gateway(None));
    s.on_text(gw, &json!({"type": "MOVE", "payload": {"host": "c1.endstep.cc", "ticket": "t"}}).to_string());
    assert!(s.on_text(gw, r#"{"type":"HELLO_SNAPSHOT","payload":{}}"#).is_empty());
    assert!(s.on_closed(gw, 1006, "").is_empty(), "la chiusura del gateway dopo MOVE non conta");
    assert_eq!(s.state(), "cell");
}

#[test]
fn parse_moved_values() {
    assert_eq!(parse_moved("MOVED:c7;cell=c7"), "c7");
    assert_eq!(parse_moved("MOVED: c-1.x "), "c-1.x");
    assert_eq!(parse_moved("MOVED:bad id"), "");
    assert_eq!(parse_moved("other"), "");
}

#[test]
fn move_to_cell_rules() {
    let mut s = sock();
    assert!(s.move_to_cell(&json!({"cell": "c2", "host": "c2.endstep.cc", "ticket": "t"})).is_none(), "socket fermo");
    to_ready(&mut s);
    assert!(s.move_to_cell(&json!({"cell": "c1", "host": "c1.endstep.cc", "ticket": "t"})).is_none(), "stessa cell");
    for bad in [
        json!({"cell": "x2", "host": "x2.endstep.cc", "ticket": "t"}),
        json!({"cell": "c2", "host": "c3.endstep.cc", "ticket": "t"}),
        json!({"cell": "c2", "host": "c2.evil.cc", "ticket": "t"}),
        json!({"cell": "c2", "host": "c2.endstep.cc", "ticket": ""}),
        json!({"cell": "c2", "host": "c2.endstep.cc", "ticket": "x".repeat(2049)}),
    ] {
        assert!(s.move_to_cell(&bad).is_none(), "{bad}");
    }
    let a = s.move_to_cell(&json!({"cell": "c2", "host": "c2.endstep.cc", "ticket": "tk"})).unwrap();
    assert!(emits(&a).contains(&SocketEvent::ReadyChanged(false)));
    assert!(last_open(&a).1.starts_with("wss://c2.endstep.cc/ws?"));
    assert_eq!(s.current_cell(), "c2");
    assert_eq!(s.state(), "cell");
}

#[test]
fn test_cell_hosts_override() {
    let mut c = config();
    c.test_cell_hosts.insert("c2.endstep.cc".into(), "127.0.0.1:9".into());
    let mut s = c.into_socket();
    to_ready(&mut s);
    let a = s.move_to_cell(&json!({"cell": "c2", "host": "c2.endstep.cc", "ticket": "tk"})).unwrap();
    assert!(last_open(&a).1.starts_with("wss://127.0.0.1:9/ws?"));
}

#[test]
fn valid_cell_hosts() {
    assert!(valid_cell_host("c2", "c2.endstep.cc", "endstep.cc"));
    assert!(!valid_cell_host("c2", "c2.endstep.cc", ""));
    assert!(!valid_cell_host("c2", "endstep.cc", "endstep.cc"));
    assert!(!valid_cell_host("c2", &format!("c2.{}", "a".repeat(260)), "endstep.cc"));
}

#[test]
fn socket_log_redacts_ticket() {
    let dir = support::tmp_dir("ws-log");
    endstep_core::log::configure(dir.clone(), true);
    let mut s = sock();
    let (gw, _) = last_open(&s.connect_gateway(None));
    s.on_text(gw, &json!({"type": "MOVE", "payload": {"host": "c1.endstep.cc", "ticket": "est1.SEGRETO"}}).to_string());
    s.on_closed(gw, 4403, "x");
    let text = std::fs::read_to_string(dir.join(format!("endstep-{}.log", endstep_core::log::today()))).unwrap();
    assert!(!text.contains("SEGRETO"), "{text}");
    assert!(text.contains("ws connect"));
}
