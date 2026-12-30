//! Esecuzione delle azioni delle macchine dei socket: connessioni WebSocket su tokio, comandi
//! verso di loro, eventi consegnati al destinatario sul thread principale.

use crate::runtime::with_runtime;
use endstep_core::net::ws::{WsCommand, run_peer};
use endstep_core::runtime::{EventPayload, TargetId};
use std::collections::HashMap;
use tokio::sync::mpsc::{UnboundedSender, unbounded_channel};

#[derive(Default)]
pub struct Peers {
    peers: HashMap<u64, UnboundedSender<WsCommand>>,
}

impl Peers {
    pub fn open(&mut self, target: TargetId, peer: u64, url: String, headers: Vec<(String, String)>) {
        let (tx, rx) = unbounded_channel();
        self.peers.insert(peer, tx);
        with_runtime(|rt| {
            let events = rt.sender();
            rt.spawn(run_peer(url, headers, rx, move |event| events.send(target, EventPayload::Ws { peer, event })));
        });
    }

    pub fn send(&self, peer: u64, text: String) {
        if let Some(tx) = self.peers.get(&peer) {
            let _ = tx.send(WsCommand::Send(text));
        }
    }

    pub fn drop_peer(&mut self, peer: u64) {
        if let Some(tx) = self.peers.remove(&peer) {
            let _ = tx.send(WsCommand::Close);
        }
    }

    pub fn forget(&mut self, peer: u64) {
        self.peers.remove(&peer);
    }

    pub fn close_all(&mut self) {
        for (_, tx) in self.peers.drain() {
            let _ = tx.send(WsCommand::Close);
        }
    }
}
