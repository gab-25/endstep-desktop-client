use endstep_core::game::bot_match::{is_guest, lobby_config, parse_decks};
use endstep_core::game::match_rules::{DeltaDecision, SeenEvents, auto_yields_payload, delta_decision, is_match_over, prompt_differs};
use serde_json::json;

#[test]
fn deltas() {
    assert_eq!(delta_decision(5, 5, true, &json!({"baseSeq": 4})), DeltaDecision::Ignore);
    assert_eq!(delta_decision(3, 5, true, &json!({})), DeltaDecision::Ignore);
    assert_eq!(delta_decision(6, 5, false, &json!({"baseSeq": 5})), DeltaDecision::Resync("delta_gap"));
    assert_eq!(delta_decision(6, 5, true, &json!({"baseSeq": 4})), DeltaDecision::Resync("base"));
    assert_eq!(delta_decision(6, 5, true, &json!({"baseSeq": "5"})), DeltaDecision::Apply);
    assert_eq!(delta_decision(-1, 5, true, &json!({"baseSeq": 5})), DeltaDecision::Apply, "senza seq si prova");
}

#[test]
fn seen_events() {
    let mut s = SeenEvents::default();
    assert!(s.accept(&json!({"type": "X", "sequenceNumber": 3})));
    assert!(!s.accept(&json!({"type": "X", "sequenceNumber": 3})), "già visto");
    assert!(s.accept(&json!({"type": "Y"})), "senza numero passa sempre");
    assert!(s.accept(&json!({"type": "GAME_STARTED", "sequenceNumber": 1})), "nuova gara: si ricomincia");
    assert!(s.accept(&json!({"type": "X", "sequenceNumber": 3})));
    assert!(s.accept(&json!({"type": "GAME_STARTED"})));
    assert!(s.accept(&json!({"type": "X", "sequenceNumber": 1})));
}

#[test]
fn prompts_and_match_over() {
    let a = Some(("PRIORITY", 1, "m"));
    assert!(!prompt_differs(a, a));
    assert!(prompt_differs(a, Some(("PRIORITY", 2, "m"))));
    assert!(prompt_differs(a, None));
    assert!(!prompt_differs(None, None));
    assert!(is_match_over(&json!({"matchScore": {"isMatchOver": true}})));
    assert!(!is_match_over(&json!({"matchScore": {"isMatchOver": "yes"}})));
    assert_eq!(auto_yields_payload(true, true), json!({"type": "SET_AUTO_YIELDS", "autoYieldAbilityKeys": [], "triggerAccept": [],
        "triggerDecline": [], "autoYieldsDisabled": true, "alwaysOrderGraveyard": true}));
    assert!(auto_yields_payload(false, false).get("alwaysOrderGraveyard").is_none());
}

#[test]
fn bot_match() {
    assert_eq!(lobby_config(&json!({"format": "Draft"}))["format"], json!("freeplay"));
    assert_eq!(lobby_config(&json!({"format": "constructed", "formatId": "duel-commander", "commanders": 1}))["formatId"], json!("duel-commander"));
    assert_eq!(lobby_config(&json!({"format": "constructed", "formatId": "Pauper"}))["formatId"], json!("casual"));
    assert_eq!(parse_decks(&json!({"data": [{"id": 1, "name": "A", "commanders": [{}, {}]}, {"id": null}, {"name": "x"}]})),
        json!([{"id": "1", "name": "A", "format": "", "formatId": "", "commanders": 2}]));
    assert_eq!(parse_decks(&json!("x")), json!([]));
    assert!(is_guest(&json!({"username": "guest_123"})));
    assert!(!is_guest(&json!({"username": "gab"})));
}
