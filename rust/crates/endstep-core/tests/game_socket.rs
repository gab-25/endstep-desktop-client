mod support;

use endstep_core::net::game_socket::{GameEvent, GameSocket, GameSocketConfig};
use endstep_core::net::socket::Action;
use serde_json::json;

fn sock() -> GameSocket {
    GameSocket::new(GameSocketConfig { user_agent: "EndstepDesktop/9.9".into(), origin: "https://endstep.cc".into(), ..Default::default() })
}

type A = Action<GameEvent>;

fn opened(a: &[A]) -> (u64, String, Vec<(String, String)>) {
    a.iter().find_map(|x| if let Action::Open { peer, url, headers } = x { Some((*peer, url.clone(), headers.clone())) } else { None }).unwrap()
}

fn sends(a: &[A]) -> Vec<String> {
    a.iter().filter_map(|x| if let Action::Send { text, .. } = x { Some(text.clone()) } else { None }).collect()
}

fn emits(a: &[A]) -> Vec<GameEvent> {
    a.iter().filter_map(|x| if let Action::Emit(e) = x { Some(e.clone()) } else { None }).collect()
}

fn state_text() -> String {
    support::fixture("game_state_initial.json")
}

#[test]
fn open_url_headers_and_attach() {
    let mut s = sock();
    let (peer, url, headers) = opened(&s.open("https://c1.endstep.cc", "play/forge-a/ws", "tkt-1", 7, None));
    assert_eq!(url, "wss://c1.endstep.cc/play/forge-a/ws");
    assert!(headers.contains(&("Origin".into(), "https://endstep.cc".into())));
    assert!(headers.contains(&("User-Agent".into(), "EndstepDesktop/9.9".into())));
    assert_eq!(sends(&s.on_open(peer)), vec![r#"{"payload":{"sinceSeq":7,"ticket":"tkt-1"},"type":"ATTACH"}"#]);
    let (_, url, _) = opened(&s.open("http://127.0.0.1:9/", "/x/ws", "t", -1, None));
    assert_eq!(url, "ws://127.0.0.1:9/x/ws");
}

#[test]
fn attach_then_state() {
    let mut s = sock();
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    s.on_open(peer);
    let a = s.on_text(peer, r#"{"type":"ATTACHED","payload":{"matchId":"m1","acts":[]}}"#);
    assert_eq!(emits(&a), vec![GameEvent::Attached(json!({"matchId": "m1", "acts": []}))]);
    let st = format!(r#"{{"type":"GAME_STATE","seq":12,"payload":{}}}"#, state_text());
    let a = s.on_text(peer, &st);
    assert!(matches!(&emits(&a)[0], GameEvent::State(v) if v.get("gameId").is_some()));
    assert_eq!(s.last_seq, 12);
}

#[test]
fn bad_state_emits_protocol_error() {
    let mut s = sock();
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    let a = s.on_text(peer, r#"{"type":"GAME_STATE","payload":{"gameId":"x"}}"#);
    assert_eq!(emits(&a), vec![GameEvent::ProtocolError { r#where: "GAME_STATE".into(), detail: "stato non valido".into() }]);
    let a = s.on_text(peer, "{rotto");
    assert_eq!(emits(&a), vec![GameEvent::ProtocolError { r#where: "decode".into(), detail: "JSON non valido o senza type".into() }]);
}

#[test]
fn other_messages() {
    let mut s = sock();
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"GAME_DELTA","seq":"5","payload":{"baseSeq":4}}"#)),
        vec![GameEvent::Delta(json!({"baseSeq": 4}), 5)]);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"GAME_DELTA","payload":{}}"#)), vec![GameEvent::Delta(json!({}), -1)]);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"GAME_EVENT","payload":{"k":1}}"#)), vec![GameEvent::Event(json!({"k": 1}))]);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"ACTION_ERROR","payload":{"e":1}}"#)), vec![GameEvent::ActionError(json!({"e": 1}))]);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"GAME_OVER","payload":{"w":1}}"#)), vec![GameEvent::GameOver(json!({"w": 1}))]);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"REFRESHED","payload":{"acts":true}}"#)), vec![GameEvent::Refreshed(true)]);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"REFRESHED","payload":{"acts":"yes"}}"#)), vec![GameEvent::Refreshed(false)]);
    assert!(emits(&s.on_text(peer, r#"{"type":"NEW","payload":{}}"#)).is_empty());
}

#[test]
fn send_action_only_when_open() {
    let mut s = sock();
    let action = json!({"type": "GAME_ACTION", "payload": {"type": "PASS_PRIORITY"}});
    let Err(a) = s.send_action(&action) else { panic!("non aperto") };
    assert_eq!(emits(&a), vec![GameEvent::ActionError(json!({"error": "not_connected"}))]);
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    assert!(s.send_action(&action).is_err(), "handshake in corso");
    s.on_open(peer);
    let Ok(a) = s.send_action(&action) else { panic!("aperto") };
    assert_eq!(sends(&a), vec![r#"{"payload":{"type":"PASS_PRIORITY"},"type":"GAME_ACTION"}"#]);
    assert_eq!(sends(&s.request_resync().unwrap()), vec![r#"{"payload":{},"type":"RESYNC"}"#]);
    assert_eq!(sends(&s.send_message("REFRESH", &json!({"ticket": "t"})).unwrap()), vec![r#"{"payload":{"ticket":"t"},"type":"REFRESH"}"#]);
}

#[test]
fn action_not_resent_after_reopen() {
    let mut s = sock();
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    s.on_open(peer);
    s.send_action(&json!({"type": "GAME_ACTION", "payload": {}})).unwrap();
    let (p2, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", 3, None));
    assert_eq!(sends(&s.on_open(p2)).len(), 1, "solo ATTACH");
}

#[test]
fn game_over_followed_by_close_is_delivered() {
    let mut s = sock();
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    s.on_open(peer);
    assert_eq!(emits(&s.on_text(peer, r#"{"type":"GAME_OVER","payload":{"winner":"p1"}}"#)).len(), 1);
    assert_eq!(emits(&s.on_closed(peer, 1000)), vec![GameEvent::Closed("closed:1000".into())]);
    assert!(s.send_action(&json!({})).is_err());
}

#[test]
fn handshake_timeout() {
    let mut s = GameSocket::new(GameSocketConfig { handshake_timeout: 0.5, ..Default::default() });
    let (peer, _, _) = opened(&s.open("http://127.0.0.1:1", "/x/ws", "t", -1, None));
    assert!(emits(&s.tick(0.3)).is_empty());
    let a = s.tick(0.3);
    assert!(a.contains(&Action::Drop { peer }));
    assert_eq!(emits(&a), vec![GameEvent::Closed("timeout".into())]);
    assert!(s.on_closed(peer, 1006).is_empty(), "la chiusura della connessione abbandonata non conta");
}

#[test]
fn ping_and_pong_timeout() {
    let mut s = GameSocket::new(GameSocketConfig { ping_interval: 0.2, pong_timeout: 0.3, ..Default::default() });
    let (peer, _, _) = opened(&s.open("https://c1.endstep.cc", "/x", "t", -1, None));
    s.on_open(peer);
    assert_eq!(sends(&s.tick(0.25)), vec![r#"{"payload":{"n":1},"type":"PING"}"#]);
    s.on_text(peer, r#"{"type":"PONG","payload":{}}"#);
    assert_eq!(sends(&s.tick(0.25)), vec![r#"{"payload":{"n":2},"type":"PING"}"#]);
    assert!(emits(&s.tick(0.2)).is_empty());
    assert_eq!(emits(&s.tick(0.2)), vec![GameEvent::Closed("pong_timeout".into())]);
}
