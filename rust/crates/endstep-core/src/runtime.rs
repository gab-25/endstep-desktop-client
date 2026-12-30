//! Runtime asincrono del core: un runtime tokio su thread di background e un canale di eventi
//! verso il thread principale di Godot, che li legge con `try_event` (mai bloccante).

use serde_json::Value;
use std::future::Future;
use std::path::PathBuf;
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::Duration;

/// Destinatario di un evento sul thread principale (un oggetto o un'operazione registrati).
pub type TargetId = u64;

/// Evento prodotto dal core per il thread principale.
#[derive(Debug, Clone, PartialEq)]
pub enum EventPayload {
    /// Risultato di un'operazione asincrona (`await` lato GDScript).
    OperationDone(Value),
    /// Esito di una richiesta REST.
    Api(Box<crate::net::api_client::ApiOutcome>),
    /// Il cookie jar è cambiato da una richiesta del core.
    JarChanged,
    /// Evento di una connessione WebSocket (`peer` = id della connessione).
    Ws { peer: u64, event: crate::net::ws::WsEvent },
    /// Solo per i test.
    Test(String),
}

/// Configurazione fornita da Godot all'avvio.
#[derive(Debug, Clone)]
pub struct RuntimeConfig {
    pub user_dir: PathBuf,
    pub jar_key: [u8; 32],
    pub base_url: String,
    pub user_agent: String,
}

/// Tempo monotono (per attese e scadenze) e tempo reale (secondi Unix).
pub trait Clock: Send + Sync {
    fn monotonic_secs(&self) -> f64;
    fn unix_secs(&self) -> f64;
}

/// Orologio di sistema.
pub struct SystemClock {
    start: std::time::Instant,
}

impl Default for SystemClock {
    fn default() -> Self {
        SystemClock { start: std::time::Instant::now() }
    }
}

impl Clock for SystemClock {
    fn monotonic_secs(&self) -> f64 {
        self.start.elapsed().as_secs_f64()
    }

    fn unix_secs(&self) -> f64 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0)
    }
}

/// Invio di eventi verso il thread principale; clonabile e usabile da qualsiasi thread.
#[derive(Clone)]
pub struct EventSender {
    tx: Sender<(TargetId, EventPayload)>,
}

impl EventSender {
    /// Un destinatario che non legge più (app in chiusura) non è un errore.
    pub fn send(&self, target: TargetId, payload: EventPayload) {
        let _ = self.tx.send((target, payload));
    }
}

pub struct Runtime {
    rt: tokio::runtime::Runtime,
    tx: Sender<(TargetId, EventPayload)>,
    rx: Receiver<(TargetId, EventPayload)>,
    config: RuntimeConfig,
}

impl Runtime {
    pub fn start(config: RuntimeConfig) -> Runtime {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("endstep-core")
            .enable_all()
            .build()
            .expect("runtime tokio");
        let (tx, rx) = channel();
        Runtime { rt, tx, rx, config }
    }

    pub fn config(&self) -> &RuntimeConfig {
        &self.config
    }

    pub fn spawn<F: Future<Output = ()> + Send + 'static>(&self, f: F) {
        self.rt.spawn(f);
    }

    pub fn handle(&self) -> tokio::runtime::Handle {
        self.rt.handle().clone()
    }

    pub fn sender(&self) -> EventSender {
        EventSender { tx: self.tx.clone() }
    }

    /// Prossimo evento pronto, senza attendere.
    pub fn try_event(&self) -> Option<(TargetId, EventPayload)> {
        self.rx.try_recv().ok()
    }

    /// Ferma il runtime: i task ancora in corso vengono abbandonati dopo `timeout`.
    pub fn shutdown(self, timeout: Duration) {
        self.rt.shutdown_timeout(timeout);
    }
}
