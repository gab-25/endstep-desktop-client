//! Config ricordata per tipo di tavolo, come `localStorage["endstep:table-memory:<gioco>"]` del
//! sito (`table_memory.gd`). Si salva nelle impostazioni, sezione `table_memory`, chiave = gioco
//! del sito, valore = lo stesso dizionario del sito.

use super::formats;
use crate::settings::SettingsStore;
use serde_json::{Map, Value, json};

pub const SECTION: &str = "table_memory";
/// Tipo di `formats::TABLE_KINDS` -> gioco del sito (chiave della memoria).
pub const KIND_KEYS: [(&str, &str); 8] = [
    ("constructed", "constructed"), ("vs_bot", "vsBot"), ("commander", "commander"), ("draft", "draft"),
    ("sealed", "sealed"), ("momir", "momir"), ("forgetful_fish", "fish"), ("freeplay", "freeplay"),
];
/// formatId dei giochi che hanno un formato proprio.
pub const SPECIAL_GAMES: [(&str, &str); 5] = [
    ("Commander", "commander"), ("canadian-highlander", "canadianHighlander"), ("duel-commander", "duelCommander"),
    ("momir-basic", "momir"), ("forgetful-fish", "fish"),
];
pub const BUCKET_GAMES: [&str; 5] = ["constructed", "commander", "draft", "sealed", "freeplay"];
/// Campi accettati alla lettura e il loro tipo.
pub const TYPES: [(&str, &str); 27] = [
    ("startingLife", "number"), ("commanderDamageToLose", "number"), ("freeMulligans", "number"),
    ("formatId", "string"), ("formatLabel", "string"), ("gamesPerMatch", "number"), ("rollbackEnabled", "boolean"),
    ("podSize", "number"), ("variant", "string"), ("packSource", "string"), ("cubeId", "string"),
    ("cubeName", "string"), ("pickTimerSeconds", "number"), ("deckBuildMinutes", "number"),
    ("packsPerPlayer", "number"), ("cardsPerPack", "number"), ("nativeBoosterSize", "boolean"),
    ("timeBankSeconds", "number"), ("aiOpponent", "boolean"), ("aiProfile", "string"),
    ("dandanMulligan", "boolean"), ("picksPerPass", "number"), ("allowUndo", "boolean"),
    ("packSets", "string[]"), ("sealedPackSets", "string[]"), ("chaosTheme", "string|null"),
    ("draftTournament", "boolean"),
];
/// Campi della config del tavolo che il sito ricorda (oltre a formatId, formatLabel e variant).
pub const REMEMBERED: [&str; 23] = [
    "gamesPerMatch", "rollbackEnabled", "podSize", "packSource", "cubeId", "pickTimerSeconds",
    "deckBuildMinutes", "packsPerPlayer", "cardsPerPack", "nativeBoosterSize", "timeBankSeconds",
    "startingLife", "commanderDamageToLose", "freeMulligans", "aiOpponent", "aiProfile", "dandanMulligan",
    "picksPerPass", "allowUndo", "packSets", "sealedPackSets", "chaosTheme", "draftTournament",
];

fn lookup<'a>(table: &'a [(&'a str, &'a str)], key: &str) -> Option<&'a str> {
    table.iter().find(|(k, _)| *k == key).map(|(_, v)| *v)
}

pub fn kind_key(kind: &str) -> Option<&'static str> {
    KIND_KEYS.iter().find(|(k, _)| *k == kind).map(|(_, v)| *v)
}

fn s(v: Option<&Value>) -> String {
    match v {
        Some(Value::String(s)) => s.clone(),
        _ => String::new(),
    }
}

/// booster, winston e richman sono "draft"; vuoto vale "constructed".
pub fn bucket_of(format: &str) -> String {
    match format {
        "booster" | "winston" | "richman" => "draft".into(),
        "" => "constructed".into(),
        other => other.into(),
    }
}

/// Gioco del sito per `{bucket, formatId}`.
pub fn game_key(bucket: &str, format_id: &str) -> String {
    if let Some(g) = lookup(&SPECIAL_GAMES, format_id) {
        return g.into();
    }
    if BUCKET_GAMES.contains(&bucket) { bucket.into() } else { "constructed".into() }
}

/// Chiave della memoria per la config di un tavolo.
pub fn key_of(config: &Value) -> String {
    if config.get("vsBot") == Some(&Value::Bool(true)) {
        return "vsBot".into();
    }
    game_key(&bucket_of(&s(config.get("format"))), &s(config.get("formatId")))
}

/// Il dizionario che il sito ricorda per la config del tavolo.
pub fn from_config(config: &Value) -> Value {
    let mut fid = s(config.get("formatId"));
    if fid.is_empty() {
        fid = formats::CASUAL.into();
    }
    let format = s(config.get("format"));
    let bucket = bucket_of(&format);
    let label = if fid == formats::CASUAL { "Casual".to_string() } else { formats::label(&bucket, &fid) };
    let mut out = Map::new();
    out.insert("formatId".into(), json!(fid));
    out.insert("formatLabel".into(), json!(label));
    if bucket == "draft" {
        let variant = if format == "winston" || format == "richman" { format.as_str() } else { "booster" };
        out.insert("variant".into(), json!(variant));
    }
    for k in REMEMBERED {
        match config.get(k) {
            None => continue,
            Some(Value::Null) if k != "chaosTheme" => continue,
            Some(v) => {
                out.insert(k.into(), num(v));
            }
        }
    }
    clean(&Value::Object(out))
}

/// Solo i campi noti, del tipo giusto e nei limiti del sito.
pub fn clean(raw: &Value) -> Value {
    let mut out = Map::new();
    let Some(obj) = raw.as_object() else { return Value::Object(out) };
    for (k, v) in obj {
        let Some(t) = lookup(&TYPES, k) else { continue };
        let v = num(v);
        if type_ok(t, &v) && valid(k, &v) {
            out.insert(k.clone(), v);
        }
    }
    Value::Object(out)
}

/// Config di `POST /lobbies` per il tipo `kind` con la memoria `memory`.
pub fn config_for(kind: &str, memory: &Value) -> Value {
    let key = kind_key(kind).unwrap_or("");
    if key.is_empty() || key == "draft" || key == "sealed" {
        return formats::table_config(kind, "");
    }
    let a = clean(memory);
    let get = |k: &str| a.get(k).cloned();
    let has = |k: &str| a.get(k).is_some();
    let nonzero = |k: &str| a.get(k).and_then(Value::as_f64).map(|f| f as i64 != 0).unwrap_or(false);
    let mut o = json!({"podSize": 2, "formatId": formats::CASUAL, "format": "constructed"});
    match key {
        "constructed" => {
            o["formatId"] = get("formatId").unwrap_or(json!(formats::CASUAL));
            o["podSize"] = get("podSize").unwrap_or(json!(2));
            if nonzero("gamesPerMatch") {
                o["gamesPerMatch"] = get("gamesPerMatch").unwrap_or_default();
            }
        }
        "vsBot" => {
            o["gamesPerMatch"] = json!(1);
            o["vsBot"] = json!(true);
            o["aiOpponent"] = get("aiOpponent").unwrap_or(json!(true));
            if !s(a.get("aiProfile")).is_empty() {
                o["aiProfile"] = get("aiProfile").unwrap_or_default();
            }
        }
        "commander" => {
            o["format"] = json!("commander");
            o["formatId"] = json!("Commander");
            o["podSize"] = get("podSize").unwrap_or(json!(2));
            if has("freeMulligans") {
                o["freeMulligans"] = get("freeMulligans").unwrap_or_default();
            }
        }
        "momir" => {
            o["formatId"] = json!("momir-basic");
            o["gamesPerMatch"] = json!(1);
        }
        "fish" => {
            o["formatId"] = json!("forgetful-fish");
            o["gamesPerMatch"] = json!(1);
            if has("dandanMulligan") {
                o["dandanMulligan"] = get("dandanMulligan").unwrap_or_default();
            }
        }
        "freeplay" => {
            o["format"] = json!("freeplay");
            o["podSize"] = get("podSize").unwrap_or(json!(2));
            for k in ["gamesPerMatch", "startingLife", "commanderDamageToLose", "freeMulligans"] {
                if has(k) {
                    o[k] = get(k).unwrap_or_default();
                }
            }
        }
        _ => {}
    }
    if key != "vsBot" && nonzero("timeBankSeconds") {
        o["timeBankSeconds"] = get("timeBankSeconds").unwrap_or_default();
    }
    if has("rollbackEnabled") {
        o["rollbackEnabled"] = get("rollbackEnabled").unwrap_or_default();
    }
    o
}

/// Memoria del tipo `kind`; `{}` se manca o senza impostazioni.
pub fn read(settings: Option<&dyn SettingsStore>, kind: &str) -> Value {
    let (Some(settings), Some(key)) = (settings, kind_key(kind)) else { return json!({}) };
    clean(&settings.get(SECTION, key).unwrap_or(Value::Null))
}

/// Ricorda la config del tavolo.
pub fn remember(settings: Option<&mut dyn SettingsStore>, config: &Value) {
    if let Some(settings) = settings {
        settings.set(SECTION, &key_of(config), from_config(config));
    }
}

fn type_ok(t: &str, v: &Value) -> bool {
    match t {
        "number" => v.is_number(),
        "string" => v.is_string(),
        "boolean" => v.is_boolean(),
        "string[]" => v.as_array().map(|a| a.iter().all(Value::is_string)).unwrap_or(false),
        "string|null" => v.is_null() || v.is_string(),
        _ => false,
    }
}

fn valid(k: &str, v: &Value) -> bool {
    let f = v.as_f64();
    let whole = f.map(|f| f == f.floor()).unwrap_or(false);
    let between = |lo: f64, hi: f64| whole && f.map(|f| f >= lo && f <= hi).unwrap_or(false);
    let one_of_num = |opts: &[f64]| f.map(|f| opts.contains(&f)).unwrap_or(false);
    let one_of_str = |opts: &[&str]| v.as_str().map(|s| opts.contains(&s)).unwrap_or(false);
    match k {
        "startingLife" | "commanderDamageToLose" => between(1.0, 999.0),
        "freeMulligans" => between(0.0, 10.0),
        "gamesPerMatch" => one_of_num(&[1.0, 3.0]),
        "packsPerPlayer" => between(1.0, 12.0),
        "cardsPerPack" | "picksPerPass" => between(1.0, 30.0),
        "variant" => one_of_str(&["booster", "winston", "richman"]),
        "packSource" => one_of_str(&["cube", "set", "chaos"]),
        "podSize" => one_of_num(&[2.0, 3.0, 4.0, 6.0, 8.0]),
        "pickTimerSeconds" | "timeBankSeconds" => between(0.0, f64::INFINITY),
        "deckBuildMinutes" => between(5.0, 120.0),
        _ => true,
    }
}

/// I numeri interi (anche float interi) tornano interi.
fn num(v: &Value) -> Value {
    if let Value::Number(n) = v
        && n.is_f64()
        && let Some(f) = n.as_f64()
        && f == f.floor()
        && f.abs() < 1e15
    {
        return json!(f as i64);
    }
    v.clone()
}
