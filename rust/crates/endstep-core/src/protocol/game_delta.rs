//! Applicazione di GAME_DELTA allo stato corrente, come `game_delta.gd` (`Te` e `I` del sito).
//! Non verifica gli hash: se l'applicazione non è possibile restituisce `None` e il chiamante
//! chiede una risincronizzazione. Lo stato di partenza non si modifica.

use super::patch;
use super::values::to_int;
use serde_json::{Map, Value};
use std::collections::HashMap;

pub const ZONES: [&str; 4] = ["battlefield", "graveyard", "exile", "commandZone"];
pub const PRIV: [&str; 4] = ["hand", "libraryTop", "exilePeek", "battlefieldPeek"];

pub fn apply(base_raw: &Value, payload: &Value) -> Option<Value> {
    let patch_v = payload.get("patch")?.as_object()?;
    let hash_v = to_int(payload.get("hashV").unwrap_or(&Value::Null), -1);
    if !(2..=4).contains(&hash_v) {
        return None;
    }
    let base = base_raw.as_object().cloned().unwrap_or_default();
    let mut n = base.clone();
    if let Some(Value::Object(st)) = patch_v.get("state") {
        for (k, v) in st {
            n.insert(k.clone(), v.clone());
        }
    }
    match payload.get("pendingAction") {
        Some(p) => {
            n.insert("pendingAction".into(), p.clone());
        }
        None => {
            n.remove("pendingAction");
        }
    }
    if let (Some(Value::Array(players)), Some(Value::Array(old))) = (patch_v.get("players"), base.get("players"))
        && !players.is_empty()
    {
        let mut by_index: HashMap<i64, &Map<String, Value>> = HashMap::new();
        for e in players {
            if let Some(o) = e.as_object()
                && let Some(i) = o.get("i")
            {
                by_index.insert(to_int(i, 0), o);
            }
        }
        let out: Vec<Value> = old
            .iter()
            .enumerate()
            .map(|(i, cur)| match (by_index.get(&(i as i64)), cur.as_object()) {
                (Some(upd), Some(cur)) => {
                    let mut m = cur.clone();
                    for (k, v) in upd.iter().filter(|(k, _)| k.as_str() != "i") {
                        m.insert(k.clone(), v.clone());
                    }
                    Value::Object(m)
                }
                _ => cur.clone(),
            })
            .collect();
        n.insert("players".into(), Value::Array(out));
    }
    if hash_v >= 3 && !apply_private(&base, &mut n, patch_v) {
        return None;
    }
    Some(Value::Object(n))
}

fn indexed(list: Option<&Value>) -> HashMap<i64, &Map<String, Value>> {
    let mut out = HashMap::new();
    if let Some(Value::Array(items)) = list {
        for e in items {
            if let Some(o) = e.as_object()
                && let Some(i) = o.get("i")
            {
                out.insert(to_int(i, 0), o);
            }
        }
    }
    out
}

fn apply_private(base: &Map<String, Value>, n: &mut Map<String, Value>, patch_v: &Map<String, Value>) -> bool {
    if let Some(Value::Object(stack)) = patch_v.get("stack") {
        let Some(r) = safe_patch(base.get("stack").unwrap_or(&Value::Null), stack) else { return false };
        n.insert("stack".into(), r);
    }
    let zones = indexed(patch_v.get("zones"));
    let priv_v = patch_v.get("priv").and_then(Value::as_object);
    let privs = indexed(priv_v.and_then(|p| p.get("players")));
    if (!zones.is_empty() || !privs.is_empty())
        && let Some(Value::Array(players)) = n.get("players").cloned()
    {
        let mut players = players;
        for (i, player) in players.iter_mut().enumerate() {
            let i = i as i64;
            if !(zones.contains_key(&i) || privs.contains_key(&i)) {
                continue;
            }
            let Some(cur) = player.as_object() else { continue };
            let mut m = cur.clone();
            if let Some(z) = zones.get(&i) {
                for zone in ZONES {
                    if let Some(Value::Object(zp)) = z.get(zone) {
                        let Some(r) = safe_patch(m.get(zone).unwrap_or(&Value::Null), zp) else { return false };
                        m.insert(zone.into(), r);
                    }
                }
            }
            if let Some(pv) = privs.get(&i) {
                if let Some(Value::Object(s)) = pv.get("set") {
                    for (k, v) in s.iter().filter(|(k, _)| PRIV.contains(&k.as_str())) {
                        m.insert(k.clone(), v.clone());
                    }
                }
                if let Some(Value::Array(u)) = pv.get("unset") {
                    for k in u.iter().filter_map(Value::as_str).filter(|k| PRIV.contains(k)) {
                        m.remove(k);
                    }
                }
            }
            *player = Value::Object(m);
        }
        n.insert("players".into(), Value::Array(players));
    }
    if let Some(p) = priv_v
        && let Some(kr) = p.get("keywordReminders")
    {
        if kr.is_null() {
            n.remove("keywordReminders");
        } else {
            n.insert("keywordReminders".into(), kr.clone());
        }
    }
    true
}

/// `Patch.apply` che rifiuta le patch malformate: `None` se non applicabile.
fn safe_patch(prev: &Value, p: &Map<String, Value>) -> Option<Value> {
    let pv = Value::Object(p.clone());
    if let Some(s) = p.get("s") {
        return Some(s.clone());
    }
    if let Some(Value::Object(_)) = p.get("o") {
        return Some(patch::apply(prev, &pv));
    }
    if let Some(Value::Array(entries)) = p.get("a") {
        let ok = entries.iter().all(|e| e.get("v").is_some() || e.get("id").is_some());
        return ok.then(|| patch::apply(prev, &pv));
    }
    None
}
