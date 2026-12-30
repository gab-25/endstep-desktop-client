//! Socket principale come macchina a stati pura (come `endstep_socket.gd`): gateway (`gw=c1`),
//! MOVE verso la cell, REAUTH_OK, HELLO_SNAPSHOT, keepalive PING/PONG e riconnessione con attesa
//! crescente. Chiusura 4307 "MOVED:<istanza>;…": riconnessione immediata con `gw=<istanza>`.
//!
//! La macchina non fa I/O: riceve eventi (`on_open`, `on_text`, `on_closed`, `tick`) e comandi
//! (`connect_gateway`, `send`, `move_to_cell`, `close`) e restituisce le azioni da eseguire
//! (aprire o chiudere una connessione, mandare un testo, emettere un segnale). Ogni connessione
//! ha un id (`peer`): gli eventi di connessioni già abbandonate si ignorano.

use super::client::SharedJar;
use super::cookie_jar::parse_url;
use crate::protocol::{messages, values::to_str};
use crate::{log, redact};
use regex::Regex;
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::LazyLock;

pub const MAX_MOVES: u32 = 5;
pub const MAX_TICKET: usize = 2048;
static INSTANCE: LazyLock<Regex> = LazyLock::new(|| Regex::new("^[A-Za-z0-9_.-]{1,64}$").unwrap());
static CELL: LazyLock<Regex> = LazyLock::new(|| Regex::new("^c[0-9]{1,3}$").unwrap());

#[derive(Debug, Clone)]
pub struct SocketConfig {
    pub base_url: String,
    /// `{mv, pv, build, cap, gw}` della configurazione del client.
    pub ws_params: Value,
    pub user_agent: String,
    pub ping_interval: f64,
    pub pong_timeout: f64,
    pub backoff: Vec<f64>,
    pub handshake_timeout: f64,
    /// Attesa dopo 4429 (troppe connessioni).
    pub long_backoff: f64,
    /// Solo test: host reale da usare al posto di un host di cell.
    pub test_cell_hosts: HashMap<String, String>,
}

impl Default for SocketConfig {
    fn default() -> Self {
        SocketConfig {
            base_url: String::new(),
            ws_params: json!({}),
            user_agent: String::new(),
            ping_interval: 25.0,
            pong_timeout: 10.0,
            backoff: vec![1.0, 2.0, 4.0, 8.0, 15.0],
            handshake_timeout: 15.0,
            long_backoff: 60.0,
            test_cell_hosts: HashMap::new(),
        }
    }
}

impl SocketConfig {
    pub fn into_socket(self) -> EndstepSocket {
        EndstepSocket::new(self)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum SocketEvent {
    ReadyChanged(bool),
    Message { r#type: String, payload: Value },
    /// L'involucro completo (type, payload e campi come matchId).
    Envelope(Value),
    ProtocolError { r#where: String, detail: String },
    Unauthorized,
    /// Chiusura definitiva (4426 build obsoleta, 4403 sessione revocata).
    FatalClose { code: i64, reason: String },
}

/// Azione di una macchina dei socket; `E` è il tipo dei suoi segnali.
#[derive(Debug, Clone, PartialEq)]
pub enum Action<E = SocketEvent> {
    Open { peer: u64, url: String, headers: Vec<(String, String)> },
    Send { peer: u64, text: String },
    Drop { peer: u64 },
    Emit(E),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum State {
    Idle,
    Gateway,
    Cell,
    Ready,
    Reconnecting,
    Closed,
}

impl State {
    pub fn as_str(&self) -> &'static str {
        match self {
            State::Idle => "idle",
            State::Gateway => "gateway",
            State::Cell => "cell",
            State::Ready => "ready",
            State::Reconnecting => "reconnecting",
            State::Closed => "closed",
        }
    }
}

pub struct EndstepSocket {
    pub config: SocketConfig,
    pub cell_origin: String,
    pub cell_bearer: String,
    state: State,
    last_url: String,
    jar: Option<SharedJar>,
    peer: Option<u64>,
    peer_open: bool,
    next_peer: u64,
    hello_sent: bool,
    ping_elapsed: f64,
    pong_wait: f64,
    retry_wait: f64,
    attempt: usize,
    was_ready: bool,
    hs_elapsed: f64,
    gw: String,
    moves: u32,
    cell: String,
}

/// Istanza dal motivo di chiusura 4307 ("MOVED:<istanza>;cell=<cell>"), "" se assente.
pub fn parse_moved(reason: &str) -> String {
    let Some(rest) = reason.strip_prefix("MOVED:") else { return String::new() };
    let inst = rest.split(';').next().unwrap_or("").trim();
    if INSTANCE.is_match(inst) { inst.into() } else { String::new() }
}

/// Host di al massimo 253 caratteri, `<cell>.<base>` con il prefisso uguale a `cell`.
pub fn valid_cell_host(cell: &str, host: &str, base: &str) -> bool {
    if host.len() > 253 || base.is_empty() {
        return false;
    }
    match host.find('.') {
        Some(dot) if dot > 0 => &host[..dot] == cell && &host[dot + 1..] == base,
        _ => false,
    }
}

fn port_suffix(url: &str) -> String {
    let rest = url.find("://").map(|i| &url[i + 3..]).unwrap_or(url);
    let hp = rest.split('/').next().unwrap_or("");
    hp.rfind(':').map(|c| hp[c..].to_string()).unwrap_or_default()
}

impl EndstepSocket {
    pub fn new(config: SocketConfig) -> EndstepSocket {
        EndstepSocket {
            config,
            cell_origin: String::new(),
            cell_bearer: String::new(),
            state: State::Idle,
            last_url: String::new(),
            jar: None,
            peer: None,
            peer_open: false,
            next_peer: 1,
            hello_sent: false,
            ping_elapsed: 0.0,
            pong_wait: -1.0,
            retry_wait: -1.0,
            attempt: 0,
            was_ready: false,
            hs_elapsed: 0.0,
            gw: String::new(),
            moves: 0,
            cell: "c1".into(),
        }
    }

    pub fn state(&self) -> &'static str {
        self.state.as_str()
    }

    /// Ultimo URL aperto, già oscurato.
    pub fn last_url(&self) -> &str {
        &self.last_url
    }

    pub fn retry_wait(&self) -> f64 {
        self.retry_wait
    }

    /// Cell del socket ("c1" sul gateway).
    pub fn current_cell(&self) -> &str {
        &self.cell
    }

    pub fn connect_gateway(&mut self, jar: Option<SharedJar>) -> Vec<Action> {
        self.jar = jar;
        self.attempt = 0;
        self.moves = 0;
        self.gw = self.config.ws_params.get("gw").map(to_str).unwrap_or_default();
        let mut out = Vec::new();
        self.open_gateway(&mut out);
        out
    }

    pub fn close(&mut self) -> Vec<Action> {
        let mut out = Vec::new();
        self.state = State::Closed;
        self.drop_peer(&mut out);
        self.set_ready(false, &mut out);
        out
    }

    /// Sposta il socket sulla cell di un `cellSocket {cell, host, ticket}`. `None` (e nessuna
    /// azione) se lo spostamento non parte. Il ticket non va nei log.
    pub fn move_to_cell(&mut self, cs: &Value) -> Option<Vec<Action>> {
        if matches!(self.state, State::Closed | State::Idle) {
            return None;
        }
        let cell = cs.get("cell")?.as_str()?;
        let host = cs.get("host")?.as_str()?;
        let ticket = cs.get("ticket")?.as_str()?;
        if !CELL.is_match(cell) || ticket.is_empty() || ticket.len() > MAX_TICKET {
            return None;
        }
        if !valid_cell_host(cell, host, &self.base_host()) || cell == self.cell {
            return None;
        }
        log::info("ws: spostamento sulla cell del tavolo", Some(&json!({"cell": cell})));
        let mut out = Vec::new();
        self.cell_origin.clear();
        self.cell_bearer.clear();
        self.set_ready(false, &mut out);
        self.open_cell(host, ticket, &mut out);
        Some(out)
    }

    /// `None` (e nessun invio) se il socket non è pronto (dopo HELLO_SNAPSHOT).
    pub fn send(&mut self, kind: &str, payload: &Value) -> Option<Vec<Action>> {
        if self.state != State::Ready {
            log::warn(&format!("ws: non inviato {kind} (socket {})", self.state.as_str()), None);
            return None;
        }
        let Some(peer) = self.open_peer() else {
            log::warn(&format!("ws: non inviato {kind}"), None);
            return None;
        };
        log::debug(&format!("ws >> {kind}"), Some(payload));
        Some(vec![Action::Send { peer, text: messages::encode(kind, payload) }])
    }

    fn open_peer(&self) -> Option<u64> {
        self.peer.filter(|_| self.peer_open)
    }

    fn scheme(&self) -> &'static str {
        if self.config.base_url.starts_with("http://") { "ws" } else { "wss" }
    }

    fn base_host(&self) -> String {
        format!("{}{}", parse_url(&self.config.base_url).host, port_suffix(&self.config.base_url))
    }

    fn query(&self, ticket: &str) -> String {
        let mut parts = Vec::new();
        for k in ["mv", "pv", "build", "cap"] {
            if let Some(v) = self.config.ws_params.get(k) {
                parts.push(format!("{k}={}", urlencoding::encode(&to_str(v))));
            }
        }
        if !self.gw.is_empty() {
            parts.push(format!("gw={}", urlencoding::encode(&self.gw)));
        }
        if !ticket.is_empty() {
            parts.push(format!("ticket={}", urlencoding::encode(ticket)));
        }
        parts.join("&")
    }

    fn open_gateway(&mut self, out: &mut Vec<Action>) {
        self.state = State::Gateway;
        self.cell = "c1".into();
        let url = format!("{}://{}/ws?{}", self.scheme(), self.base_host(), self.query(""));
        self.open(url, out);
    }

    fn open_cell(&mut self, host: &str, ticket: &str, out: &mut Vec<Action>) {
        self.state = State::Cell;
        if let Some(dot) = host.find('.')
            && dot > 0
            && CELL.is_match(&host[..dot])
        {
            self.cell = host[..dot].into();
        }
        let real = self.config.test_cell_hosts.get(host).cloned().unwrap_or_else(|| host.to_string());
        let url = format!("{}://{real}/ws?{}", self.scheme(), self.query(ticket));
        self.open(url, out);
    }

    fn open(&mut self, url: String, out: &mut Vec<Action>) {
        self.drop_peer(out);
        self.last_url = redact::url(&url);
        self.hs_elapsed = 0.0;
        self.hello_sent = false;
        self.pong_wait = -1.0;
        self.ping_elapsed = 0.0;
        let mut headers = vec![
            ("User-Agent".to_string(), self.config.user_agent.clone()),
            // Come il browser: il gateway reale risponde 403 all'handshake senza Origin.
            ("Origin".to_string(), self.config.base_url.trim_end_matches('/').to_string()),
        ];
        if let Some(jar) = &self.jar {
            let http = url.replacen("wss://", "https://", 1).replacen("ws://", "http://", 1);
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs_f64())
                .unwrap_or(0.0);
            let cookie = jar.lock().header_for(&http, now);
            if !cookie.is_empty() {
                headers.push(("Cookie".into(), cookie));
            }
        }
        let peer = self.next_peer;
        self.next_peer += 1;
        self.peer = Some(peer);
        self.peer_open = false;
        log::info(&format!("ws connect {}", redact::url(&url)), None);
        out.push(Action::Open { peer, url, headers });
    }

    fn drop_peer(&mut self, out: &mut Vec<Action>) {
        if let Some(p) = self.peer.take() {
            out.push(Action::Drop { peer: p });
        }
        self.peer_open = false;
    }

    fn set_ready(&mut self, v: bool, out: &mut Vec<Action>) {
        if v != self.was_ready {
            self.was_ready = v;
            out.push(Action::Emit(SocketEvent::ReadyChanged(v)));
        }
    }

    fn schedule_retry(&mut self, wait: Option<f64>, out: &mut Vec<Action>) {
        self.drop_peer(out);
        if self.state == State::Closed {
            return;
        }
        self.state = State::Reconnecting;
        self.cell_origin.clear();
        self.cell_bearer.clear();
        self.set_ready(false, out);
        let backoff = &self.config.backoff;
        self.retry_wait = wait.unwrap_or_else(|| {
            if backoff.is_empty() { 1.0 } else { backoff[self.attempt.min(backoff.len() - 1)] }
        });
        self.attempt += 1;
        log::warn(&format!("ws: riconnessione tra {:.1}s", self.retry_wait), None);
    }

    fn send_text(&self, text: &str, out: &mut Vec<Action>) {
        if let Some(peer) = self.open_peer() {
            out.push(Action::Send { peer, text: text.into() });
        }
    }

    pub fn on_open(&mut self, peer: u64) -> Vec<Action> {
        let mut out = Vec::new();
        if self.peer != Some(peer) {
            return out;
        }
        self.peer_open = true;
        if !self.hello_sent {
            self.hello_sent = true;
            self.send_text(&messages::to_wire(&messages::hello(&json!({}))), &mut out);
        }
        out
    }

    pub fn tick(&mut self, delta: f64) -> Vec<Action> {
        let mut out = Vec::new();
        if self.state == State::Reconnecting {
            self.retry_wait -= delta;
            if self.retry_wait <= 0.0 {
                self.open_gateway(&mut out);
            }
            return out;
        }
        if self.peer.is_none() {
            return out;
        }
        if matches!(self.state, State::Gateway | State::Cell) {
            self.hs_elapsed += delta;
            if self.hs_elapsed >= self.config.handshake_timeout {
                log::warn("ws: timeout dell'handshake", None);
                self.schedule_retry(None, &mut out);
                return out;
            }
        }
        if self.peer_open {
            self.tick_keepalive(delta, &mut out);
        }
        out
    }

    fn tick_keepalive(&mut self, delta: f64, out: &mut Vec<Action>) {
        if self.pong_wait >= 0.0 {
            self.pong_wait += delta;
            if self.pong_wait >= self.config.pong_timeout {
                log::warn("ws: nessun PONG", None);
                self.schedule_retry(None, out);
            }
            return;
        }
        self.ping_elapsed += delta;
        if self.ping_elapsed >= self.config.ping_interval {
            self.ping_elapsed = 0.0;
            self.pong_wait = 0.0;
            self.send_text(r#"{"type":"PING"}"#, out);
        }
    }

    pub fn on_text(&mut self, peer: u64, text: &str) -> Vec<Action> {
        let mut out = Vec::new();
        if self.peer != Some(peer) {
            return out;
        }
        let m = messages::decode(text);
        let Some(kind) = m.get("type").and_then(Value::as_str).map(str::to_string) else {
            out.push(Action::Emit(SocketEvent::ProtocolError {
                r#where: "decode".into(),
                detail: "JSON non valido o senza type".into(),
            }));
            return out;
        };
        let payload = m.get("payload").cloned().unwrap_or_else(|| json!({}));
        messages::log_received("ws << ", &m, false);
        // Ogni messaggio ricevuto prova che la connessione è viva e azzera l'attesa del PONG.
        self.pong_wait = -1.0;
        self.ping_elapsed = 0.0;
        match kind.as_str() {
            "PONG" => {}
            "MOVE" => {
                let host = payload.get("host").map(to_str).unwrap_or_default();
                let ticket = payload.get("ticket").map(to_str).unwrap_or_default();
                if host.is_empty() || ticket.is_empty() {
                    out.push(Action::Emit(SocketEvent::ProtocolError {
                        r#where: "MOVE".into(),
                        detail: "host o ticket mancante".into(),
                    }));
                } else {
                    match payload.get("to") {
                        Some(Value::String(to)) if INSTANCE.is_match(to) => self.gw = to.clone(),
                        None | Some(Value::Null) => {}
                        Some(_) => log::warn("ws: MOVE.to non valido, gw invariato", None),
                    }
                    self.cell_origin.clear();
                    self.cell_bearer.clear();
                    self.set_ready(false, &mut out);
                    self.open_cell(&host, &ticket, &mut out);
                    if let Some(Value::String(mc)) = payload.get("cell")
                        && CELL.is_match(mc)
                    {
                        self.cell = mc.clone();
                    }
                }
            }
            "REAUTH_OK" => match payload.get("cellCredential") {
                Some(cred) if cred.is_object() => {
                    self.cell_origin = cred.get("origin").map(to_str).unwrap_or_default();
                    self.cell_bearer = cred.get("bearer").map(to_str).unwrap_or_default();
                }
                _ => out.push(Action::Emit(SocketEvent::ProtocolError {
                    r#where: "REAUTH_OK".into(),
                    detail: "cellCredential mancante".into(),
                })),
            },
            "HELLO_SNAPSHOT" => {
                self.state = State::Ready;
                self.attempt = 0;
                self.moves = 0;
                self.set_ready(true, &mut out);
            }
            other => log::info(&format!("ws: tipo non gestito {other}"), None),
        }
        out.push(Action::Emit(SocketEvent::Message { r#type: kind, payload }));
        out.push(Action::Emit(SocketEvent::Envelope(m)));
        out
    }

    pub fn on_closed(&mut self, peer: u64, code: i64, reason: &str) -> Vec<Action> {
        let mut out = Vec::new();
        if self.peer != Some(peer) {
            return out;
        }
        let moved = parse_moved(reason);
        if code == 4307 && !moved.is_empty() && self.moves < MAX_MOVES {
            log::info(&format!("ws chiuso 4307, istanza {moved}"), None);
            self.moves += 1;
            self.gw = moved;
            self.open_gateway(&mut out);
        } else if code == 4401 {
            self.state = State::Closed;
            self.drop_peer(&mut out);
            self.set_ready(false, &mut out);
            out.push(Action::Emit(SocketEvent::Unauthorized));
        } else if code == 4426 || code == 4403 {
            self.state = State::Closed;
            self.drop_peer(&mut out);
            self.set_ready(false, &mut out);
            log::warn(&format!("ws chiuso in modo definitivo (codice {code})"), None);
            out.push(Action::Emit(SocketEvent::FatalClose { code, reason: redact::text(reason) }));
        } else if code == 4429 {
            log::warn("ws chiuso 4429: troppe connessioni, attesa lunga", None);
            let wait = self.config.long_backoff;
            self.schedule_retry(Some(wait), &mut out);
        } else {
            log::warn(&format!("ws chiuso (codice {code}, motivo {})", redact::text(reason)), None);
            self.schedule_retry(None, &mut out);
        }
        out
    }
}
