mod support;

use endstep_core::protocol::replay::ReplayFile;

fn load() -> ReplayFile {
    ReplayFile::from_bytes(&support::fixture_bytes("replay_pauper_1.esreplay")).unwrap()
}

#[test]
fn loads_header() {
    let r = load();
    assert_eq!(r.header["format"], "endstep-replay");
    assert_eq!(r.header["players"].as_array().unwrap().len(), 2);
}

#[test]
fn rejects_non_replay() {
    assert!(ReplayFile::from_bytes(b"[application]\nconfig").is_none());
    assert!(ReplayFile::from_bytes(&[0x1f]).is_none());
    assert!(ReplayFile::from_bytes(&[0x1f, 0x8b, 0, 0]).is_none(), "gzip troncato");
}

#[test]
fn states_follow_diffs() {
    let r = load();
    let states = r.states();
    assert!(states.len() > 100);
    assert!(states.iter().all(|s| s.players.len() == 2));
    let mut in_chapter = false;
    let mut done = false;
    let mut idx = 0;
    let mut last = None;
    for f in &r.frames {
        match f.get("k").and_then(|k| k.as_str()) {
            Some("key") | Some("diff") => {
                if in_chapter && !done {
                    last = Some(&states[idx]);
                }
                idx += 1;
            }
            Some("chapter") => {
                let edge = f.get("edge").and_then(|e| e.as_str());
                if edge == Some("start") && !done {
                    in_chapter = true;
                } else if edge == Some("end") && in_chapter {
                    done = true;
                }
            }
            _ => {}
        }
    }
    assert!(last.unwrap().players.iter().any(|p| p.life < 20));
}

#[test]
fn hidden_cards_stay_hidden() {
    let r = load();
    let states = r.states();
    let last = states.last().unwrap();
    let seat = r.header["seat"].clone();
    let me = r.header["players"].as_array().unwrap().iter().find(|p| p["seat"] == seat).unwrap()["name"].as_str().unwrap().to_string();
    let mut checked = 0;
    for p in last.players.iter().filter(|p| p.name != me) {
        for c in &p.hand {
            checked += 1;
            assert_eq!(c.name, "Hidden card");
        }
    }
    assert!(checked > 0);
}

#[test]
fn every_replay_fixture_loads() {
    for f in ["replay_bot_bo3_mulligan.esreplay", "replay_bot_bo3_sideboard.esreplay", "replay_bot_bo3_three_games.esreplay"] {
        assert!(!ReplayFile::from_bytes(&support::fixture_bytes(f)).unwrap().states().is_empty(), "{f}");
    }
}
