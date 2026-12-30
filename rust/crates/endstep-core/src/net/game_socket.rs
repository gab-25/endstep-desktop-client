//! Socket di una partita sulla cell come macchina a stati pura (come `game_socket.gd`). Non
//! ritenta mai un'azione e non si riconnette da solo: dopo `Closed` il servizio partita richiama
//! `open` (con `since_seq`).

use super::client::SharedJar;
use super::cookie_jar::parse_url;
use super::socket::Action;
use crate::protocol::models::GameState;
use crate::protocol::{messages, values::to_int};
use crate::{log, redact};
use serde_json::{Value, json};

#[derive(Debug, Clone)]
pub struct GameSocketConfig {
    pub user_agent: String,
    /// Header Origin dell'handshake (il sito, es. https://endstep.cc).
    pub origin: String,
    pub ping_interval: f64,
    pub pong_timeout: f64,
    pub handshake_timeout: f64,
}

impl Default for GameSocketConfig {
    fn default() -> Self {
        GameSocketConfig {
            user_agent: String::new(),
            origin: String::new(),
            ping_interval: 25.0,
            pong_timeout: 10.0,
            handshake_timeout: 15.0,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum GameEvent {
    Attached(Value),
    /// Dizionario di un GAME_STATE valido.
    State(Value),
    Event(Value),
    ActionError(Value),
    GameOver(Value),
    /// GAME_DELTA con il `seq` dell'involucro (-1 se assente).
    Delta(Value, i64),
    Refreshed(bool),
    Closed(String),
    ProtocolError { r#where: String, detail: String },
}

type Out = Vec<Action<GameEvent>>;

pub struct GameSocket {
    pub config: GameSocketConfig,
    pub last_url: String,
    /// `seq` dell'involucro dell'ultimo GAME_STATE ricevuto (-1 se assente).
    pub last_seq: i64,
    peer: Option<u64>,
    peer_open: bool,
    next_peer: u64,
    hs_elapsed: f64,
    ticket: String,
    since_seq: i64,
    attach_sent: bool,
    ping_n: i64,
    ping_elapsed: f64,
    pong_wait: f64,
}

impl GameSocket {
    pub fn new(config: GameSocketConfig) -> GameSocket {
        GameSocket {
            config,
            last_url: String::new(),
            last_seq: -1,
            peer: None,
            peer_open: false,
            next_peer: 1,
            hs_elapsed: 0.0,
            ticket: String::new(),
            since_seq: -1,
            attach_sent: false,
            ping_n: 0,
            ping_elapsed: 0.0,
            pong_wait: -1.0,
        }
    }

    pub fn open(&mut self, cell_origin: &str, path: &str, ticket: &str, since_seq: i64, jar: Option<&SharedJar>) -> Out {
        let mut out = self.close();
        let u = parse_url(cell_origin);
        let rest = cell_origin.find("://").map(|i| &cell_origin[i + 3..]).unwrap_or(cell_origin);
        let hostport = rest.split('/').next().unwrap_or("");
        let scheme = if u.scheme == "http" { "ws" } else { "wss" };
        let path = if path.starts_with('/') { path.to_string() } else { format!("/{path}") };
        let url = format!("{scheme}://{hostport}{path}");
        self.last_url = redact::url(&url);
        self.ticket = ticket.into();
        self.since_seq = since_seq;
        self.attach_sent = false;
        self.ping_elapsed = 0.0;
        self.pong_wait = -1.0;
        self.hs_elapsed = 0.0;
        let mut headers = vec![("User-Agent".to_string(), self.config.user_agent.clone())];
        if !self.config.origin.is_empty() {
            headers.push(("Origin".into(), self.config.origin.clone()));
        }
        if let Some(jar) = jar {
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
        log::info(&format!("game ws connect {}", self.last_url), None);
        out.push(Action::Open { peer, url, headers });
        out
    }

    pub fn close(&mut self) -> Out {
        self.peer_open = false;
        self.peer.take().map(|peer| vec![Action::Drop { peer }]).unwrap_or_default()
    }

    fn open_peer(&self) -> Option<u64> {
        self.peer.filter(|_| self.peer_open)
    }

    /// `action` è l'involucro di `messages::game_action`. Invio unico, nessun ritentativo. `Err`
    /// (con `ActionError`) se il socket non è aperto.
    pub fn send_action(&mut self, action: &Value) -> Result<Out, Out> {
        let kind = action.get("type").map(crate::protocol::values::to_str).unwrap_or_default();
        let Some(peer) = self.open_peer() else {
            log::warn(&format!("game ws: non inviato {kind}"), None);
            return Err(vec![Action::Emit(GameEvent::ActionError(json!({"error": "not_connected"})))]);
        };
        log::info(&format!("game ws >> {kind}"), Some(action.get("payload").unwrap_or(&json!({}))));
        Ok(vec![Action::Send { peer, text: messages::to_wire(action) }])
    }

    /// RESYNC {}: il server rimanda lo stato completo. `None` se il socket non è aperto.
    pub fn request_resync(&mut self) -> Option<Out> {
        let peer = self.open_peer()?;
        log::info("game ws >> RESYNC", None);
        Some(vec![Action::Send { peer, text: messages::encode("RESYNC", &json!({})) }])
    }

    /// Messaggio di controllo (es. REFRESH {ticket}). Il payload non si logga.
    pub fn send_message(&mut self, kind: &str, payload: &Value) -> Option<Out> {
        let peer = self.open_peer()?;
        log::info(&format!("game ws >> {kind}"), None);
        Some(vec![Action::Send { peer, text: messages::encode(kind, payload) }])
    }

    pub fn on_open(&mut self, peer: u64) -> Out {
        if self.peer != Some(peer) {
            return Vec::new();
        }
        self.peer_open = true;
        if self.attach_sent {
            return Vec::new();
        }
        self.attach_sent = true;
        vec![Action::Send { peer, text: messages::to_wire(&messages::attach(&self.ticket, self.since_seq)) }]
    }

    pub fn on_closed(&mut self, peer: u64, code: i64) -> Out {
        if self.peer != Some(peer) {
            return Vec::new();
        }
        self.peer = None;
        self.peer_open = false;
        vec![Action::Emit(GameEvent::Closed(format!("closed:{code}")))]
    }

    pub fn tick(&mut self, delta: f64) -> Out {
        let Some(peer) = self.peer else { return Vec::new() };
        if !self.peer_open {
            self.hs_elapsed += delta;
            if self.hs_elapsed >= self.config.handshake_timeout {
                log::warn("game ws: timeout dell'handshake", None);
                let mut out = self.close();
                out.push(Action::Emit(GameEvent::Closed("timeout".into())));
                return out;
            }
            return Vec::new();
        }
        if self.pong_wait >= 0.0 {
            self.pong_wait += delta;
            if self.pong_wait >= self.config.pong_timeout {
                let mut out = self.close();
                out.push(Action::Emit(GameEvent::Closed("pong_timeout".into())));
                return out;
            }
            return Vec::new();
        }
        self.ping_elapsed += delta;
        if self.ping_elapsed >= self.config.ping_interval {
            self.ping_elapsed = 0.0;
            self.pong_wait = 0.0;
            self.ping_n += 1;
            return vec![Action::Send { peer, text: messages::encode("PING", &json!({"n": self.ping_n})) }];
        }
        Vec::new()
    }

    pub fn on_text(&mut self, peer: u64, text: &str) -> Out {
        if self.peer != Some(peer) {
            return Vec::new();
        }
        let m = messages::decode(text);
        let Some(kind) = m.get("type").and_then(Value::as_str).map(str::to_string) else {
            return vec![Action::Emit(GameEvent::ProtocolError {
                r#where: "decode".into(),
                detail: "JSON non valido o senza type".into(),
            })];
        };
        let payload = m.get("payload").cloned().unwrap_or_else(|| json!({}));
        messages::log_received("game ws << ", &m, true);
        let seq = to_int(m.get("seq").unwrap_or(&Value::Null), -1);
        let e = match kind.as_str() {
            "PONG" => {
                self.pong_wait = -1.0;
                return Vec::new();
            }
            "ATTACHED" => GameEvent::Attached(payload),
            "GAME_STATE" => {
                self.last_seq = seq;
                if GameState::from_value(&payload).is_none() {
                    GameEvent::ProtocolError { r#where: "GAME_STATE".into(), detail: "stato non valido".into() }
                } else {
                    GameEvent::State(payload)
                }
            }
            "GAME_EVENT" => GameEvent::Event(payload),
            "ACTION_ERROR" => GameEvent::ActionError(payload),
            "GAME_OVER" => GameEvent::GameOver(payload),
            "REFRESHED" => GameEvent::Refreshed(payload.get("acts") == Some(&Value::Bool(true))),
            "GAME_DELTA" => GameEvent::Delta(payload, seq),
            other => {
                log::info(&format!("game ws: tipo non gestito {other}"), None);
                return Vec::new();
            }
        };
        vec![Action::Emit(e)]
    }
}
