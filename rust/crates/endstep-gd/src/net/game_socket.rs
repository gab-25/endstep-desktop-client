//! `GameSocket` (sostituisce `game_socket.gd`): socket di una partita sulla cell. La logica è la
//! macchina del core (`net::game_socket`); questo nodo la guida ed esegue le sue azioni.

use super::cookie_jar::CookieJar;
use super::socket_io::Peers;
use crate::convert::{json_to_dictionary, variant_to_json};
use crate::protocol::models::game_state::GameState;
use crate::runtime::{register_target, unregister_target};
use endstep_core::net::game_socket::{self as core, GameEvent, GameSocketConfig};
use endstep_core::net::socket::Action;
use endstep_core::net::ws::WsEvent;
use endstep_core::runtime::{EventPayload, TargetId};
use godot::classes::{INode, Node, Script};
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = Node)]
pub struct GameSocket {
    base: Base<Node>,
    #[var]
    pub user_agent: GString,
    /// Header Origin dell'handshake (il sito, es. https://endstep.cc).
    #[var]
    pub origin: GString,
    #[var]
    pub jar: Option<Gd<CookieJar>>,
    #[var]
    pub ping_interval: f64,
    #[var]
    pub pong_timeout: f64,
    #[var]
    pub handshake_timeout: f64,
    #[allow(dead_code)]
    #[var(get = get_last_url, no_set)]
    last_url: GString,
    /// `seq` dell'involucro dell'ultimo GAME_STATE ricevuto (-1 se assente).
    #[allow(dead_code)]
    #[var(get = get_last_seq, no_set)]
    last_seq: i64,
    machine: core::GameSocket,
    peers: Peers,
    target: Option<TargetId>,
}

#[godot_api]
impl INode for GameSocket {
    fn init(base: Base<Node>) -> Self {
        let d = GameSocketConfig::default();
        GameSocket {
            base,
            user_agent: GString::new(),
            origin: GString::new(),
            jar: None,
            ping_interval: d.ping_interval,
            pong_timeout: d.pong_timeout,
            handshake_timeout: d.handshake_timeout,
            last_url: GString::new(),
            last_seq: -1,
            machine: core::GameSocket::new(d),
            peers: Peers::default(),
            target: None,
        }
    }

    fn ready(&mut self) {
        self.ensure_config();
    }

    fn process(&mut self, delta: f64) {
        self.sync_config();
        let actions = self.machine.tick(delta);
        let emits = self.perform(actions);
        self.emit_all(emits);
    }
}

impl Drop for GameSocket {
    fn drop(&mut self) {
        self.peers.close_all();
        if let Some(t) = self.target.take() {
            unregister_target(t);
        }
    }
}

fn signal_of(e: GameEvent) -> (&'static str, Vec<Variant>) {
    let d = |v: &serde_json::Value| json_to_dictionary(v).to_variant();
    match e {
        GameEvent::Attached(v) => ("attached", vec![d(&v)]),
        GameEvent::State(v) => {
            let gs = GameState::build(json_to_dictionary(&v));
            ("state_received", vec![gs.map(|g| g.to_variant()).unwrap_or_default()])
        }
        GameEvent::Event(v) => ("event_received", vec![d(&v)]),
        GameEvent::ActionError(v) => ("action_error", vec![d(&v)]),
        GameEvent::GameOver(v) => ("game_over", vec![d(&v)]),
        GameEvent::Delta(v, seq) => ("delta_received", vec![d(&v), seq.to_variant()]),
        GameEvent::Refreshed(acts) => ("refreshed", vec![acts.to_variant()]),
        GameEvent::Closed(reason) => ("closed", vec![reason.to_variant()]),
        GameEvent::ProtocolError { r#where, detail } => ("protocol_error", vec![r#where.to_variant(), detail.to_variant()]),
    }
}

impl GameSocket {
    fn ensure_config(&mut self) {
        if !self.user_agent.is_empty() && !self.origin.is_empty() {
            return;
        }
        let Ok(mut script) = try_load::<Script>("res://src/core/client_config.gd") else { return };
        let Ok(cfg) = script.call("load_config", &[]).try_to::<Gd<Object>>() else { return };
        if self.user_agent.is_empty() {
            self.user_agent = cfg.get("user_agent").to();
        }
        if self.origin.is_empty() {
            self.origin = GString::from(cfg.get("base_url").to_string().trim_end_matches('/'));
        }
    }

    fn sync_config(&mut self) {
        let c = &mut self.machine.config;
        c.user_agent = self.user_agent.to_string();
        c.origin = self.origin.to_string();
        c.ping_interval = self.ping_interval;
        c.pong_timeout = self.pong_timeout;
        c.handshake_timeout = self.handshake_timeout;
    }

    fn target(&mut self) -> TargetId {
        if let Some(t) = self.target {
            return t;
        }
        let id = self.base().instance_id();
        let t = register_target(Box::new(move |payload| {
            let EventPayload::Ws { peer, event } = payload else { return true };
            let Ok(mut s) = Gd::<GameSocket>::try_from_instance_id(id) else { return false };
            let emits = {
                let mut b = s.bind_mut();
                let actions = match event {
                    WsEvent::Open => b.machine.on_open(peer),
                    WsEvent::Text(t) => b.machine.on_text(peer, &t),
                    WsEvent::Closed { code, .. } => {
                        b.peers.forget(peer);
                        b.machine.on_closed(peer, code)
                    }
                };
                b.perform(actions)
            };
            for e in emits {
                let (name, args) = signal_of(e);
                s.emit_signal(name, &args);
            }
            true
        }));
        self.target = Some(t);
        t
    }

    fn perform(&mut self, actions: Vec<Action<GameEvent>>) -> Vec<GameEvent> {
        let mut emits = Vec::new();
        for a in actions {
            match a {
                Action::Open { peer, url, headers } => {
                    let t = self.target();
                    self.peers.open(t, peer, url, headers);
                }
                Action::Send { peer, text } => self.peers.send(peer, text),
                Action::Drop { peer } => self.peers.drop_peer(peer),
                Action::Emit(e) => emits.push(e),
            }
        }
        emits
    }

    fn emit_all(&mut self, emits: Vec<GameEvent>) {
        for e in emits {
            let (name, args) = signal_of(e);
            self.base_mut().emit_signal(name, &args);
        }
    }
}

#[godot_api]
impl GameSocket {
    #[signal]
    fn attached(info: VarDictionary);
    #[signal]
    fn state_received(state: Gd<GameState>);
    #[signal]
    fn event_received(event: VarDictionary);
    #[signal]
    fn action_error(payload: VarDictionary);
    #[signal]
    fn game_over(payload: VarDictionary);
    /// GAME_DELTA con il `seq` dell'involucro (-1 se assente): lo applica il servizio partita.
    #[signal]
    fn delta_received(payload: VarDictionary, seq: i64);
    /// Risposta a REFRESH {ticket}: il diritto di agire da questo socket è rinnovato o no.
    #[signal]
    fn refreshed(acts: bool);
    #[signal]
    fn closed(reason: GString);
    #[signal]
    fn protocol_error(r#where: GString, detail: GString);

    #[func]
    fn get_last_url(&self) -> GString {
        GString::from(self.machine.last_url.as_str())
    }

    #[func]
    fn get_last_seq(&self) -> i64 {
        self.machine.last_seq
    }

    #[func]
    fn open(&mut self, cell_origin: GString, path: GString, ticket: GString, #[opt(default = -1)] since_seq: i64) {
        crate::core::log::logger();
        self.ensure_config();
        self.sync_config();
        let jar = self.jar.as_ref().map(|j| j.bind().shared.clone());
        let actions = self.machine.open(&cell_origin.to_string(), &path.to_string(), &ticket.to_string(), since_seq, jar.as_ref());
        let emits = self.perform(actions);
        self.emit_all(emits);
    }

    #[func]
    fn close(&mut self) {
        let actions = self.machine.close();
        self.perform(actions);
    }

    /// `action` è l'involucro prodotto da Messages.game_action. Invio unico, nessun ritentativo.
    /// false (con action_error) se il socket non è aperto.
    #[func]
    fn send_action(&mut self, action: VarDictionary) -> bool {
        match self.machine.send_action(&variant_to_json(&action.to_variant())) {
            Ok(actions) => {
                self.perform(actions);
                true
            }
            Err(actions) => {
                let emits = self.perform(actions);
                self.emit_all(emits);
                false
            }
        }
    }

    /// RESYNC {} (dopo un GAME_DELTA non applicabile): il server rimanda lo stato completo.
    #[func]
    fn request_resync(&mut self) -> bool {
        let Some(actions) = self.machine.request_resync() else { return false };
        self.perform(actions);
        true
    }

    /// Messaggio di controllo (es. REFRESH {ticket}). Il payload non si logga.
    #[func]
    fn send_message(&mut self, r#type: GString, payload: VarDictionary) -> bool {
        let Some(actions) = self.machine.send_message(&r#type.to_string(), &variant_to_json(&payload.to_variant())) else {
            return false;
        };
        self.perform(actions);
        true
    }
}
