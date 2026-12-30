//! `EndstepSocket` (sostituisce `endstep_socket.gd`): socket principale. La logica è la macchina
//! a stati del core (`net::socket`); questo nodo la guida con il tempo (`_process`) e con gli
//! eventi delle connessioni, esegue le sue azioni ed emette i segnali senza tenere occupato
//! l'oggetto (chi ascolta può richiamare `send`, `close`, …).

use super::cookie_jar::CookieJar;
use super::socket_io::Peers;
use crate::convert::{dictionary_to_json, json_to_dictionary, variant_to_json};
use crate::runtime::{register_target, unregister_target};
use endstep_core::net::socket::{self as core, Action, SocketConfig, SocketEvent};
use endstep_core::net::ws::WsEvent;
use endstep_core::runtime::{EventPayload, TargetId};
use godot::classes::{INode, Node, Script};
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = Node)]
pub struct EndstepSocket {
    base: Base<Node>,
    #[var]
    pub base_url: GString,
    #[var]
    pub ws_params: VarDictionary,
    #[var]
    pub user_agent: GString,
    #[var]
    pub ping_interval: f64,
    #[var]
    pub pong_timeout: f64,
    #[var]
    pub backoff: VarArray,
    #[var]
    pub handshake_timeout: f64,
    /// Attesa dopo 4429 (troppe connessioni).
    #[var]
    pub long_backoff: f64,
    /// Solo test: host reale (`127.0.0.1:<porta>`) al posto di un host di cell.
    #[var]
    pub test_cell_hosts: VarDictionary,
    #[allow(dead_code)]
    #[var(get = get_cell_origin, set = set_cell_origin)]
    cell_origin: GString,
    #[allow(dead_code)]
    #[var(get = get_cell_bearer, set = set_cell_bearer)]
    cell_bearer: GString,
    /// idle, gateway, cell, ready, reconnecting, closed
    #[allow(dead_code)]
    #[var(get = get_state, no_set)]
    state: GString,
    /// Ultimo URL aperto, già oscurato.
    #[allow(dead_code)]
    #[var(get = get_last_url, no_set)]
    last_url: GString,
    machine: core::EndstepSocket,
    peers: Peers,
    target: Option<TargetId>,
}

#[godot_api]
impl INode for EndstepSocket {
    fn init(base: Base<Node>) -> Self {
        let d = SocketConfig::default();
        EndstepSocket {
            base,
            base_url: GString::new(),
            ws_params: VarDictionary::new(),
            user_agent: GString::new(),
            ping_interval: d.ping_interval,
            pong_timeout: d.pong_timeout,
            backoff: d.backoff.iter().map(|f| f.to_variant()).collect(),
            handshake_timeout: d.handshake_timeout,
            long_backoff: d.long_backoff,
            test_cell_hosts: VarDictionary::new(),
            cell_origin: GString::new(),
            cell_bearer: GString::new(),
            state: GString::new(),
            last_url: GString::new(),
            machine: core::EndstepSocket::new(d),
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

impl Drop for EndstepSocket {
    fn drop(&mut self) {
        self.peers.close_all();
        if let Some(t) = self.target.take() {
            unregister_target(t);
        }
    }
}

/// Nome e argomenti del segnale di un evento della macchina.
fn signal_of(e: SocketEvent) -> (&'static str, Vec<Variant>) {
    match e {
        SocketEvent::ReadyChanged(v) => ("ready_changed", vec![v.to_variant()]),
        SocketEvent::Message { r#type, payload } => {
            ("message", vec![r#type.to_variant(), json_to_dictionary(&payload).to_variant()])
        }
        SocketEvent::Envelope(m) => ("envelope_received", vec![json_to_dictionary(&m).to_variant()]),
        SocketEvent::ProtocolError { r#where, detail } => ("protocol_error", vec![r#where.to_variant(), detail.to_variant()]),
        SocketEvent::Unauthorized => ("unauthorized", vec![]),
        SocketEvent::FatalClose { code, reason } => ("fatal_close", vec![code.to_variant(), reason.to_variant()]),
    }
}

impl EndstepSocket {
    /// Come `_ready` dello script: senza indirizzo si legge `ClientConfig`.
    fn ensure_config(&mut self) {
        if !self.base_url.is_empty() {
            return;
        }
        let Ok(mut script) = try_load::<Script>("res://src/core/client_config.gd") else { return };
        let Ok(cfg) = script.call("load_config", &[]).try_to::<Gd<Object>>() else { return };
        self.base_url = cfg.get("base_url").to();
        self.ws_params = cfg.get("ws_params").to();
        self.user_agent = cfg.get("user_agent").to();
    }

    fn sync_config(&mut self) {
        let c = &mut self.machine.config;
        c.base_url = self.base_url.to_string();
        c.ws_params = dictionary_to_json(&self.ws_params);
        c.user_agent = self.user_agent.to_string();
        c.ping_interval = self.ping_interval;
        c.pong_timeout = self.pong_timeout;
        c.backoff = self.backoff.iter_shared().filter_map(|v| v.try_to::<f64>().ok()).collect();
        c.handshake_timeout = self.handshake_timeout;
        c.long_backoff = self.long_backoff;
        c.test_cell_hosts =
            self.test_cell_hosts.iter_shared().map(|(k, v)| (k.to_string(), v.to_string())).collect();
    }

    fn target(&mut self) -> TargetId {
        if let Some(t) = self.target {
            return t;
        }
        let id = self.base().instance_id();
        let t = register_target(Box::new(move |payload| {
            let EventPayload::Ws { peer, event } = payload else { return true };
            let Ok(mut s) = Gd::<EndstepSocket>::try_from_instance_id(id) else { return false };
            let emits = {
                let mut b = s.bind_mut();
                let actions = match event {
                    WsEvent::Open => b.machine.on_open(peer),
                    WsEvent::Text(t) => b.machine.on_text(peer, &t),
                    WsEvent::Closed { code, reason } => {
                        b.peers.forget(peer);
                        b.machine.on_closed(peer, code, &reason)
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

    /// Esegue l'I/O delle azioni e restituisce i segnali da emettere, nell'ordine.
    fn perform(&mut self, actions: Vec<Action>) -> Vec<SocketEvent> {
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

    /// Emette dall'interno di un metodo: `base_mut` sospende il borrow di `self`, così chi ascolta
    /// può richiamare il socket.
    fn emit_all(&mut self, emits: Vec<SocketEvent>) {
        for e in emits {
            let (name, args) = signal_of(e);
            self.base_mut().emit_signal(name, &args);
        }
    }
}

#[godot_api]
impl EndstepSocket {
    #[signal]
    fn ready_changed(ready: bool);
    #[signal]
    fn message(r#type: GString, payload: VarDictionary);
    /// Come `message`, ma con l'involucro completo (type, payload e campi come matchId).
    #[signal]
    fn envelope_received(msg: VarDictionary);
    #[signal]
    fn protocol_error(r#where: GString, detail: GString);
    #[signal]
    fn unauthorized();
    /// Chiusura definitiva (4426 build obsoleta, 4403 sessione revocata): nessuna riconnessione.
    #[signal]
    fn fatal_close(code: i64, reason: GString);

    #[constant]
    const MAX_MOVES: i64 = core::MAX_MOVES as i64;
    #[constant]
    const MAX_TICKET: i64 = core::MAX_TICKET as i64;

    #[func]
    fn get_cell_origin(&self) -> GString {
        GString::from(self.machine.cell_origin.as_str())
    }

    #[func]
    fn set_cell_origin(&mut self, v: GString) {
        self.machine.cell_origin = v.to_string();
    }

    #[func]
    fn get_cell_bearer(&self) -> GString {
        GString::from(self.machine.cell_bearer.as_str())
    }

    #[func]
    fn set_cell_bearer(&mut self, v: GString) {
        self.machine.cell_bearer = v.to_string();
    }

    #[func]
    fn get_state(&self) -> GString {
        GString::from(self.machine.state())
    }

    #[func]
    fn get_last_url(&self) -> GString {
        GString::from(self.machine.last_url())
    }

    /// Solo test: attesa residua prima della riconnessione.
    #[func]
    fn retry_wait(&self) -> f64 {
        self.machine.retry_wait()
    }

    #[func]
    fn connect_gateway(&mut self, jar: Option<Gd<CookieJar>>) {
        crate::core::log::logger();
        self.ensure_config();
        self.sync_config();
        let shared = jar.map(|j| j.bind().shared.clone());
        let actions = self.machine.connect_gateway(shared);
        let emits = self.perform(actions);
        self.emit_all(emits);
    }

    #[func]
    fn close(&mut self) {
        let actions = self.machine.close();
        let emits = self.perform(actions);
        self.emit_all(emits);
    }

    /// Cell del socket ("c1" sul gateway).
    #[func]
    fn current_cell(&self) -> GString {
        GString::from(self.machine.current_cell())
    }

    /// Sposta il socket sulla cell di un `cellSocket {cell, host, ticket}`; true se parte.
    #[func]
    fn move_to_cell(&mut self, cs: VarDictionary) -> bool {
        self.sync_config();
        let Some(actions) = self.machine.move_to_cell(&dictionary_to_json(&cs)) else { return false };
        let emits = self.perform(actions);
        self.emit_all(emits);
        true
    }

    #[func]
    fn valid_cell_host(cell: GString, host: GString, base: GString) -> bool {
        core::valid_cell_host(&cell.to_string(), &host.to_string(), &base.to_string())
    }

    /// false (e nessun invio) se il socket non è pronto.
    #[func]
    fn send(&mut self, r#type: GString, payload: VarDictionary) -> bool {
        let payload = variant_to_json(&payload.to_variant());
        let Some(actions) = self.machine.send(&r#type.to_string(), &payload) else { return false };
        self.perform(actions);
        true
    }

    #[func]
    fn parse_moved(reason: GString) -> GString {
        GString::from(core::parse_moved(&reason.to_string()).as_str())
    }
}
