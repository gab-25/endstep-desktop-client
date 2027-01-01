//! Regole della pagina Limited, lette dall'hub così come arriva (campi mancanti = default).
//! Fonti: bundle `RankedDraftView-*.js` del sito e risposte dal vivo (2027-01-01).
use serde_json::Value;

/// Intero anche se arriva come decimale (da GDScript `JSON.parse_string`).
fn num(v: &Value) -> Option<f64> {
    v.as_f64().filter(|f| f.is_finite())
}

fn obj(v: &Value) -> Option<&Value> {
    v.is_object().then_some(v)
}

fn text<'a>(v: &'a Value, k: &str) -> &'a str {
    v.get(k).and_then(Value::as_str).unwrap_or_default()
}

fn run_of(hub: &Value) -> Option<&Value> {
    hub.get("run").and_then(obj)
}

fn slots(run: &Value) -> &[Value] {
    run.get("slots").and_then(Value::as_array).map(Vec::as_slice).unwrap_or_default()
}

fn has_live_slot(run: &Value) -> bool {
    slots(run).iter().any(|s| text(s, "state") == "matched")
}

fn queued(run: &Value) -> bool {
    run.get("queuedSince").is_some_and(|q| !q.is_null())
}

/// Stato della pagina: senza run `pod` o `offer`; con la run, in quest'ordine, `settling`,
/// `drafting`, `building`, `playing` (uno slot `matched`), `looking` (`queuedSince`), `ready`.
pub fn page_state(hub: &Value) -> &'static str {
    let Some(run) = run_of(hub) else {
        return if hub.get("pod").and_then(obj).is_some() { "pod" } else { "offer" };
    };
    match text(run, "status") {
        "settling" => "settling",
        "drafting" => "drafting",
        "building" => "building",
        _ if has_live_slot(run) => "playing",
        _ if queued(run) => "looking",
        _ => "ready",
    }
}

/// Cosa mostra la pagina: `run` (run aperta o pod), `closed` (`entry` non null), `empty`
/// (nessun prodotto), `products`.
pub fn page_view(hub: &Value) -> &'static str {
    if run_of(hub).is_some() || hub.get("pod").and_then(obj).is_some() {
        "run"
    } else if hub.get("entry").and_then(obj).is_some() {
        "closed"
    } else if hub.get("products").and_then(Value::as_array).is_none_or(Vec::is_empty) {
        "empty"
    } else {
        "products"
    }
}

/// Secondi fra due letture dell'hub: 3 con qualcosa in corso, altrimenti 30.
pub fn poll_seconds(hub: &Value) -> i64 {
    let busy_run = run_of(hub)
        .is_some_and(|r| queued(r) || matches!(text(r, "status"), "settling" | "drafting") || has_live_slot(r));
    let open = |k: &str| hub.get(k).and_then(obj).is_some();
    if open("pod") || open("readyCheck") || busy_run { 3 } else { 30 }
}

#[derive(Debug, Clone, PartialEq)]
pub struct EntryNotice {
    pub title: &'static str,
    pub error: String,
    pub settings: bool,
}

/// Avviso di chiusura per `entry` (null = si entra).
pub fn entry_notice(hub: &Value) -> Option<EntryNotice> {
    let entry = hub.get("entry").and_then(obj)?;
    let code = text(entry, "code");
    let title = match code {
        "disabled" => "Ranked is closed right now",
        "restricted" | "leave_cost_undecided" => "Ranked is in testing",
        _ => "Ranked isn’t open to you yet",
    };
    let error = format!("{} Open tables below are open to everyone.", text(entry, "error")).trim_start().to_string();
    Some(EntryNotice { title, error, settings: matches!(code, "guest_username" | "no_credential") })
}

fn thousands(n: i64) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            out.push(',');
        }
        out.push(c);
    }
    out
}

/// Costo dell'uscita dalla run (`Ie` del sito).
pub fn leave_text(run: &Value) -> String {
    if run.pointer("/leaveQuote/free").and_then(Value::as_bool) == Some(true) {
        return "Leaving now is free: it uses your free leave.".into();
    }
    let n = run.get("leaveCostNow").and_then(num).map(|c| (-c).round() as i64).unwrap_or(0);
    if n <= 0 { "Leaving now costs no rating".into() } else { format!("Leaving now costs {} rating", thousands(n)) }
}

/// Primo slot `matched`: (indice, `matchId` o "", `matchDbId` o "").
pub fn live_slot(run: &Value) -> Option<(usize, String, String)> {
    let id = |s: &Value, k: &str| match s.get(k) {
        Some(Value::String(x)) => x.clone(),
        Some(Value::Number(n)) => n.to_string(),
        _ => String::new(),
    };
    slots(run)
        .iter()
        .enumerate()
        .find(|(_, s)| text(s, "state") == "matched")
        .map(|(i, s)| (i, id(s, "matchId"), id(s, "matchDbId")))
}

/// Risposta `{run}` di una mutazione: run aperta in `hub.run`, chiusa in testa a `hub.recent`.
pub fn apply_run(hub: &mut Value, run: Value) {
    if !hub.is_object() {
        *hub = Value::Object(Default::default());
    }
    if matches!(text(&run, "status"), "settled" | "void") {
        let id = run.get("id").cloned();
        hub["run"] = Value::Null;
        let mut recent: Vec<Value> = hub.get("recent").and_then(Value::as_array).cloned().unwrap_or_default();
        recent.retain(|r| r.get("id") != id.as_ref());
        recent.insert(0, run);
        hub["recent"] = Value::Array(recent);
    } else {
        hub["run"] = run;
    }
}

/// Millisecondi da `now_ms` a `iso` (negativi se passato); None se la data non si legge.
pub fn ms_until(iso: &str, now_ms: i64) -> Option<i64> {
    chrono::DateTime::parse_from_rfc3339(iso).ok().map(|t| t.timestamp_millis() - now_ms)
}

/// Il `readyCheck` se esiste, non è già confermato e non è scaduto.
pub fn open_ready_check(hub: &Value, now_ms: i64) -> Option<Value> {
    let rc = hub.get("readyCheck").and_then(obj)?;
    if rc.get("confirmed").and_then(Value::as_bool) == Some(true) {
        return None;
    }
    let left = ms_until(text(rc, "expiresAt"), now_ms)?;
    (left > 0).then(|| rc.clone())
}

pub fn product_of(hub: &Value, id: &str) -> Option<Value> {
    hub.get("products")?.as_array()?.iter().find(|p| text(p, "id") == id).cloned()
}

/// Vinte, perse e pari dagli slot giocati.
pub fn record(run: &Value) -> (i64, i64, i64) {
    let mut r = (0, 0, 0);
    for s in slots(run).iter().filter(|s| text(s, "state") == "played") {
        match text(s, "result") {
            "win" => r.0 += 1,
            "loss" => r.1 += 1,
            "draw" => r.2 += 1,
            _ => {}
        }
    }
    r
}
