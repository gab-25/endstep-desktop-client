//! Nodo `EndstepRuntime` (autoload `Runtime`), registro dei destinatari degli eventi del core e
//! operazioni attese con `await` da GDScript.
//!
//! Tutto ciò che sta qui gira sul thread principale di Godot: il registro è `thread_local!`.

use crate::convert::{json_to_variant, variant_to_json};
use endstep_core::runtime::{EventPayload, Runtime, RuntimeConfig, TargetId};
use godot::classes::{INode, Node, Os, RefCounted, Script};
use godot::prelude::*;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Duration;

static RUNTIME: Mutex<Option<Runtime>> = Mutex::new(None);

/// Gestore di un evento: restituisce `false` per togliersi dal registro.
type Handler = Box<dyn FnMut(EventPayload) -> bool>;

thread_local! {
    static HANDLERS: RefCell<HashMap<TargetId, Handler>> = RefCell::new(HashMap::new());
    static NEXT_ID: Cell<TargetId> = const { Cell::new(1) };
    static OPERATIONS: Cell<usize> = const { Cell::new(0) };
    /// Operazioni già risolte, da emettere al prossimo `_process`.
    static LATER: RefCell<Vec<(Gd<Operation>, Variant)>> = const { RefCell::new(Vec::new()) };
}

/// Esegue `f` col runtime del core, avviandolo se serve.
pub fn with_runtime<R>(f: impl FnOnce(&Runtime) -> R) -> R {
    let mut guard = RUNTIME.lock().unwrap_or_else(|e| e.into_inner());
    if guard.is_none() {
        *guard = Some(Runtime::start(load_config()));
    }
    f(guard.as_ref().expect("runtime"))
}

fn load_config() -> RuntimeConfig {
    let os = Os::singleton();
    let key_src = GString::from(&format!("endstep-cookies:{}", os.get_unique_id()));
    let digest = key_src.sha256_buffer();
    let mut jar_key = [0u8; 32];
    jar_key.copy_from_slice(&digest.as_slice()[..32]);
    let (base_url, user_agent) = client_config();
    RuntimeConfig {
        user_dir: PathBuf::from(os.get_user_data_dir().to_string()),
        jar_key,
        base_url,
        user_agent,
    }
}

/// `ClientConfig.load_config()` (GDScript): indirizzo del server e user agent.
fn client_config() -> (String, String) {
    let script = try_load::<Script>("res://src/core/client_config.gd");
    let Ok(mut script) = script else {
        return ("https://endstep.cc".into(), "EndstepDesktop/0".into());
    };
    let cfg = script.call("load_config", &[]);
    let Ok(cfg) = cfg.try_to::<Gd<Object>>() else {
        return ("https://endstep.cc".into(), "EndstepDesktop/0".into());
    };
    (cfg.get("base_url").to_string(), cfg.get("user_agent").to_string())
}

pub fn register_target(handler: Handler) -> TargetId {
    let id = NEXT_ID.with(|n| {
        let id = n.get();
        n.set(id + 1);
        id
    });
    HANDLERS.with(|h| h.borrow_mut().insert(id, handler));
    id
}

pub fn unregister_target(id: TargetId) {
    HANDLERS.with(|h| h.borrow_mut().remove(&id));
}

/// Nuova operazione: restituisce l'id a cui il core manda `OperationDone` e il `Signal` da
/// restituire a GDScript. `map` converte il risultato del core nel valore atteso dallo script.
/// L'operazione resta viva nel registro finché non emette (un `Signal` non la tiene viva).
pub fn new_operation(map: impl FnOnce(EventPayload) -> Variant + 'static) -> (TargetId, Signal) {
    let op = Operation::new_gd();
    let signal = Signal::from_object_signal(&op, "done");
    let mut map = Some(map);
    let mut held = Some(op);
    OPERATIONS.with(|c| c.set(c.get() + 1));
    let id = register_target(Box::new(move |payload| {
        if let (Some(map), Some(mut op)) = (map.take(), held.take()) {
            // Un panic nella conversione non deve lasciare l'`await` sospeso: si emette `null`.
            let value = guarded("operation", move || map(payload)).unwrap_or_default();
            OPERATIONS.with(|c| c.set(c.get().saturating_sub(1)));
            op.emit_signal("done", &[value]);
        }
        false
    }));
    (id, signal)
}

/// Operazione col risultato JSON del core convertito in `Variant`.
pub fn new_json_operation() -> (TargetId, Signal) {
    new_operation(|payload| match payload {
        EventPayload::OperationDone(v) => json_to_variant(&v),
        _ => Variant::nil(),
    })
}

/// Risultato già pronto: il `Signal` emette al prossimo `_process`, mai durante la chiamata.
pub fn resolve_later(value: Variant) -> Signal {
    let op = Operation::new_gd();
    let signal = Signal::from_object_signal(&op, "done");
    OPERATIONS.with(|c| c.set(c.get() + 1));
    LATER.with(|l| l.borrow_mut().push((op, value)));
    signal
}

/// Avvia un task del core per l'operazione `id`. Se il task va in panic, l'operazione riceve
/// comunque `fallback` (l'`await` in GDScript riprende) e il panic finisce nel log.
pub fn spawn_operation<F>(id: TargetId, fut: F, fallback: EventPayload)
where
    F: std::future::Future<Output = ()> + Send + 'static,
{
    use futures_util::FutureExt;
    with_runtime(|rt| {
        let tx = rt.sender();
        rt.spawn(async move {
            if std::panic::AssertUnwindSafe(fut).catch_unwind().await.is_err() {
                endstep_core::log::error("panic in un task del core", None);
                tx.send(id, fallback);
            }
        });
    });
}

thread_local! {
    static TEST_CALLS: Cell<i64> = const { Cell::new(0) };
}

/// Libera gli oggetti Godot tenuti dal registro (gestori e operazioni in attesa) prima che il
/// motore si spenga.
pub fn release_godot_objects() {
    let handlers = HANDLERS.with(|h| std::mem::take(&mut *h.borrow_mut()));
    drop(handlers);
    let later = LATER.with(|l| std::mem::take(&mut *l.borrow_mut()));
    drop(later);
    OPERATIONS.with(|c| c.set(0));
}

/// Esegue `f` intercettando i panic: li scrive nel log e restituisce `None`.
pub fn guarded<T>(what: &str, f: impl FnOnce() -> T) -> Option<T> {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(v) => Some(v),
        Err(e) => {
            let msg = e
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| e.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "panic".into());
            godot_error!("endstep-core: panic in {what}: {msg}");
            None
        }
    }
}

/// Consegna gli eventi pronti all'inizio della chiamata; quelli prodotti durante la consegna
/// aspettano il frame successivo.
fn drain() {
    let later = LATER.with(|l| std::mem::take(&mut *l.borrow_mut()));
    let mut events = Vec::new();
    {
        let guard = RUNTIME.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(rt) = guard.as_ref() {
            while let Some(e) = rt.try_event() {
                events.push(e);
            }
        }
    }
    for (mut op, value) in later {
        OPERATIONS.with(|c| c.set(c.get().saturating_sub(1)));
        guarded("operation", || op.emit_signal("done", &[value]));
    }
    for (id, payload) in events {
        let handler = HANDLERS.with(|h| h.borrow_mut().remove(&id));
        let Some(mut handler) = handler else { continue };
        // Un panic non toglie il gestore: un socket resterebbe sordo per sempre.
        let keep = guarded("event", || handler(payload)).unwrap_or(true);
        if keep {
            HANDLERS.with(|h| {
                h.borrow_mut().entry(id).or_insert(handler);
            });
        }
    }
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct Operation {
    base: Base<RefCounted>,
}

#[godot_api]
impl Operation {
    #[signal]
    fn done(result: Variant);
}

/// Il nodo non svuota la coda nel proprio `_process`: lì sarebbe "occupato" (`&mut self`) e una
/// coroutine GDScript ripresa dall'emissione che lo richiamasse farebbe fallire il borrow.
/// La consegna avviene invece su `SceneTree.process_frame`, con un `Callable` che non tocca il
/// nodo (emesso a ogni frame, anche in pausa).
#[derive(GodotClass)]
#[class(base = Node, init)]
pub struct EndstepRuntime {
    base: Base<Node>,
    drain_callable: Option<Callable>,
}

#[godot_api]
impl INode for EndstepRuntime {
    fn enter_tree(&mut self) {
        with_runtime(|_| ());
        let callable = Callable::from_fn("endstep_drain", |_args| {
            drain();
        });
        let mut tree = self.base().get_tree();
        tree.connect("process_frame", &callable);
        self.drain_callable = Some(callable);
    }

    fn exit_tree(&mut self) {
        if let Some(callable) = self.drain_callable.take() {
            let mut tree = self.base().get_tree();
            tree.disconnect("process_frame", &callable);
        }
        let rt = RUNTIME.lock().unwrap_or_else(|e| e.into_inner()).take();
        if let Some(rt) = rt {
            rt.shutdown(Duration::from_secs(2));
        }
    }
}

#[godot_api]
impl EndstepRuntime {
    /// Solo per i test: `v` restituito al prossimo frame.
    #[func]
    fn debug_echo_later(&self, v: Variant) -> Signal {
        resolve_later(v)
    }

    /// Solo per i test: `v` restituito da un task del core dopo `ms` millisecondi.
    #[func]
    fn debug_echo_async(&self, v: Variant, ms: i64) -> Signal {
        let (id, signal) = new_json_operation();
        let value = variant_to_json(&v);
        with_runtime(|rt| {
            let tx = rt.sender();
            rt.spawn(async move {
                tokio::time::sleep(Duration::from_millis(ms.max(0) as u64)).await;
                tx.send(id, EventPayload::OperationDone(value));
            });
        });
        signal
    }

    /// Solo per i test: operazioni create e non ancora emesse.
    #[func]
    fn debug_pending_operations(&self) -> i64 {
        OPERATIONS.with(|c| c.get() as i64)
    }

    /// Solo per i test: JSON → `Variant` con le regole dei numeri.
    #[func]
    fn debug_json_roundtrip(&self, text: GString) -> Variant {
        match serde_json::from_str::<serde_json::Value>(&text.to_string()) {
            Ok(v) => json_to_variant(&v),
            Err(_) => Variant::nil(),
        }
    }

    /// Solo per i test: un task che va in panic; l'`await` riprende con `null`.
    #[func]
    fn debug_panic_async(&self) -> Signal {
        let (id, signal) = new_json_operation();
        spawn_operation(id, async { panic!("prova") }, EventPayload::OperationDone(serde_json::Value::Null));
        signal
    }

    /// Solo per i test: un'operazione la cui conversione va in panic; l'`await` riprende con `null`.
    #[func]
    fn debug_map_panic(&self) -> Signal {
        let (id, signal) = new_operation(|_| -> Variant { panic!("prova") });
        with_runtime(|rt| rt.sender().send(id, EventPayload::OperationDone(serde_json::Value::Null)));
        signal
    }

    /// Solo per i test: un gestore che va in panic a ogni evento e conta le chiamate.
    #[func]
    fn debug_panicking_target(&self) -> i64 {
        TEST_CALLS.with(|c| c.set(0));
        register_target(Box::new(|_| {
            TEST_CALLS.with(|c| c.set(c.get() + 1));
            panic!("prova");
        })) as i64
    }

    #[func]
    fn debug_send_test(&self, id: i64) {
        with_runtime(|rt| rt.sender().send(id as TargetId, EventPayload::Test(String::new())));
    }

    #[func]
    fn debug_target_calls(&self) -> i64 {
        TEST_CALLS.with(|c| c.get())
    }

    /// Solo per i test: un panic intercettato restituisce `null`.
    #[func]
    fn debug_panic(&self) -> Variant {
        guarded("debug_panic", || -> Variant { panic!("prova") }).unwrap_or_default()
    }
}
