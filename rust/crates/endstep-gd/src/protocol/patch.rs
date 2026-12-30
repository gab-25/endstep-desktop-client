//! `Patch` e `GameDelta` (sostituiscono `patch.gd` e `game_delta.gd`).
//!
//! Qui lavorano direttamente sui `Dictionary`/`Array` di Godot con la stessa condivisione
//! strutturale degli script originali: si duplica in superficie solo ciò che la patch tocca, il
//! resto resta lo stesso oggetto. Convertire l'intero stato in JSON e ritorno a ogni frame costava
//! circa 300 volte tanto. Le versioni su `serde_json::Value` (`endstep_core::protocol::{patch,
//! game_delta}`) restano per i servizi del core; i casi di test sono gli stessi.

use crate::convert::array_items;
use crate::protocol::models::card::variant_to_int;
use godot::prelude::*;

fn as_dict(v: &Variant) -> Option<VarDictionary> {
    (v.get_type() == VariantType::DICTIONARY).then(|| v.to::<VarDictionary>())
}

/// Come `Patch.apply` di `patch.gd`. Le voci malformate (non dizionario) si saltano invece di
/// fermare lo script.
pub fn patch_apply(prev: &Variant, p: &VarDictionary) -> Variant {
    if let Some(s) = p.get("s") {
        return s;
    }
    if p.contains_key("o") {
        let mut n = as_dict(prev).map(|d| d.duplicate_shallow()).unwrap_or_default();
        if let Some(ops) = p.get("o").as_ref().and_then(as_dict) {
            for (k, op) in ops.iter_shared() {
                if let Some(op) = as_dict(&op) {
                    let cur = n.get(&k).unwrap_or_default();
                    n.set(&k, &patch_apply(&cur, &op));
                }
            }
        }
        for k in array_items(&p.get("d").unwrap_or_default()) {
            n.remove(&k);
        }
        return n.to_variant();
    }
    let mut by_id = VarDictionary::new();
    for e in array_items(prev) {
        if let Some(d) = as_dict(&e)
            && let Some(id) = d.get("id")
            && matches!(id.get_type(), VariantType::STRING | VariantType::INT)
        {
            by_id.set(&id, &e);
        }
    }
    let mut out = VarArray::new();
    for e in array_items(&p.get("a").unwrap_or_default()) {
        let Some(e) = as_dict(&e) else { continue };
        if let Some(v) = e.get("v") {
            out.push(&v);
            continue;
        }
        let old = e.get("id").and_then(|id| by_id.get(&id)).unwrap_or_default();
        match e.get("p").as_ref().and_then(as_dict) {
            Some(sub) => out.push(&patch_apply(&old, &sub)),
            None => out.push(&old),
        }
    }
    out.to_variant()
}

const ZONES: [&str; 4] = ["battlefield", "graveyard", "exile", "commandZone"];
const PRIV: [&str; 4] = ["hand", "libraryTop", "exilePeek", "battlefieldPeek"];

fn indexed(list: Option<Variant>) -> std::collections::HashMap<i64, VarDictionary> {
    let mut out = std::collections::HashMap::new();
    for e in array_items(&list.unwrap_or_default()) {
        if let Some(d) = as_dict(&e)
            && let Some(i) = d.get("i")
        {
            out.insert(variant_to_int(&i, 0), d);
        }
    }
    out
}

/// `Patch.apply` che rifiuta le patch malformate: `None` se non applicabile.
fn safe_patch(prev: &Variant, p: &VarDictionary) -> Option<Variant> {
    if let Some(s) = p.get("s") {
        return Some(s);
    }
    if p.get("o").as_ref().and_then(as_dict).is_some() {
        return Some(patch_apply(prev, p));
    }
    let a = p.get("a").filter(|a| a.get_type() == VariantType::ARRAY)?;
    let ok = array_items(&a).iter().all(|e| as_dict(e).is_some_and(|d| d.contains_key("v") || d.contains_key("id")));
    ok.then(|| patch_apply(prev, p))
}

/// Come `GameDelta.apply` di `game_delta.gd`: nuovo dizionario di stato o `None`.
pub fn game_delta_apply(base_raw: &VarDictionary, payload: &VarDictionary) -> Option<VarDictionary> {
    let patch = payload.get("patch").as_ref().and_then(as_dict)?;
    let hash_v = variant_to_int(&payload.get("hashV").unwrap_or_default(), -1);
    if !(2..=4).contains(&hash_v) {
        return None;
    }
    let mut n = base_raw.duplicate_shallow();
    if let Some(st) = patch.get("state").as_ref().and_then(as_dict) {
        for (k, v) in st.iter_shared() {
            n.set(&k, &v);
        }
    }
    match payload.get("pendingAction") {
        Some(p) => {
            n.set("pendingAction", &p);
        }
        None => {
            n.remove("pendingAction");
        }
    }
    let players = patch.get("players").filter(|p| p.get_type() == VariantType::ARRAY);
    let old = base_raw.get("players").filter(|p| p.get_type() == VariantType::ARRAY);
    if let (Some(players), Some(old)) = (players, old)
        && !array_items(&players).is_empty()
    {
        let by_index = indexed(Some(players));
        let mut out = VarArray::new();
        for (i, cur) in array_items(&old).into_iter().enumerate() {
            match (by_index.get(&(i as i64)), as_dict(&cur)) {
                (Some(upd), Some(cur)) => {
                    let mut m = cur.duplicate_shallow();
                    for (k, v) in upd.iter_shared() {
                        if k.to_string() != "i" {
                            m.set(&k, &v);
                        }
                    }
                    out.push(&m.to_variant());
                }
                _ => out.push(&cur),
            }
        }
        n.set("players", &out.to_variant());
    }
    if hash_v >= 3 && !apply_private(base_raw, &mut n, &patch) {
        return None;
    }
    Some(n)
}

fn apply_private(base: &VarDictionary, n: &mut VarDictionary, patch: &VarDictionary) -> bool {
    if let Some(stack) = patch.get("stack").as_ref().and_then(as_dict) {
        let Some(r) = safe_patch(&base.get("stack").unwrap_or_default(), &stack) else { return false };
        n.set("stack", &r);
    }
    let zones = indexed(patch.get("zones"));
    let priv_d = patch.get("priv").as_ref().and_then(as_dict);
    let privs = indexed(priv_d.as_ref().and_then(|p| p.get("players")));
    if (!zones.is_empty() || !privs.is_empty())
        && let Some(players) = n.get("players").filter(|p| p.get_type() == VariantType::ARRAY)
    {
        let mut list = VarArray::new();
        for (i, player) in array_items(&players).into_iter().enumerate() {
            let i = i as i64;
            let cur = as_dict(&player);
            let (Some(cur), true) = (cur, zones.contains_key(&i) || privs.contains_key(&i)) else {
                list.push(&player);
                continue;
            };
            let mut m = cur.duplicate_shallow();
            if let Some(z) = zones.get(&i) {
                for zone in ZONES {
                    if let Some(zp) = z.get(zone).as_ref().and_then(as_dict) {
                        let Some(r) = safe_patch(&m.get(zone).unwrap_or_default(), &zp) else { return false };
                        m.set(zone, &r);
                    }
                }
            }
            if let Some(pv) = privs.get(&i) {
                if let Some(s) = pv.get("set").as_ref().and_then(as_dict) {
                    for (k, v) in s.iter_shared() {
                        if PRIV.contains(&k.to_string().as_str()) {
                            m.set(&k, &v);
                        }
                    }
                }
                for k in array_items(&pv.get("unset").unwrap_or_default()) {
                    if PRIV.contains(&k.to_string().as_str()) {
                        m.remove(&k);
                    }
                }
            }
            list.push(&m.to_variant());
        }
        n.set("players", &list.to_variant());
    }
    if let Some(p) = priv_d
        && let Some(kr) = p.get("keywordReminders")
    {
        if kr.is_nil() {
            n.remove("keywordReminders");
        } else {
            n.set("keywordReminders", &kr);
        }
    }
    true
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct Patch {
    base: Base<RefCounted>,
}

#[godot_api]
impl Patch {
    #[func]
    fn apply(prev: Variant, p: VarDictionary) -> Variant {
        patch_apply(&prev, &p)
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct GameDelta {
    base: Base<RefCounted>,
}

#[godot_api]
impl GameDelta {
    /// Nuovo dizionario di stato, o `null` se il delta non si può applicare. `base_raw` non si
    /// modifica.
    #[func]
    fn apply(base_raw: VarDictionary, payload: VarDictionary) -> Variant {
        game_delta_apply(&base_raw, &payload).map(|d| d.to_variant()).unwrap_or_default()
    }
}
