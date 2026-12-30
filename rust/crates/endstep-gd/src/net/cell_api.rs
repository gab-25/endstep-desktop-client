//! `CellApiCore`: nucleo di `CellApi` (la facciata `cell_api.gd` resta per il costruttore
//! `CellApi.new(api, sock)` e i default `null`). La logica di instradamento sta nel core.

use super::api_client::{ApiClientCore, api_operation, body_of};
use crate::runtime::with_runtime;
use endstep_core::net::cell_api::{self as core, SocketCreds};
use endstep_core::net::client::Client;
use endstep_core::net::http::Method;
use endstep_core::runtime::{EventPayload, SystemClock};
use godot::prelude::*;
use std::sync::Arc;

#[derive(GodotClass)]
#[class(base = RefCounted)]
pub struct CellApiCore {
    base: Base<RefCounted>,
    pub core: Arc<core::CellApi>,
    api: Option<Gd<ApiClientCore>>,
    sock: Option<Gd<Object>>,
    /// Solo test: se non vuota, l'origine del token deve essere esattamente questa.
    #[allow(dead_code)]
    #[var(get = get_trusted_test_origin, set = set_trusted_test_origin)]
    trusted_test_origin: GString,
}

#[godot_api]
impl IRefCounted for CellApiCore {
    fn init(base: Base<RefCounted>) -> Self {
        let client = Client::new(super::transport(), Arc::new(SystemClock::default()));
        CellApiCore { base, core: core::CellApi::new(client), api: None, sock: None, trusted_test_origin: GString::new() }
    }
}

fn prop(sock: &Option<Gd<Object>>, name: &str) -> String {
    match sock {
        Some(s) if s.is_instance_valid() => {
            let v = s.get(name);
            if v.is_nil() { String::new() } else { v.to_string() }
        }
        _ => String::new(),
    }
}

impl CellApiCore {
    pub fn socket_creds(&self) -> SocketCreds {
        SocketCreds { origin: prop(&self.sock, "cell_origin"), bearer: prop(&self.sock, "cell_bearer") }
    }
}

#[godot_api]
impl CellApiCore {
    #[constant]
    const MAX_TTL_MS: i64 = core::MAX_TTL_MS;
    #[constant]
    const RENEW_MARGIN_MS: i64 = core::RENEW_MARGIN_MS;
    #[constant]
    const MAX_ROUTES: i64 = core::MAX_ROUTES as i64;
    #[constant]
    const MAX_CREDS: i64 = core::MAX_CREDS as i64;

    #[func]
    fn get_trusted_test_origin(&self) -> GString {
        GString::from(self.core.trusted_test_origin().as_str())
    }

    #[func]
    fn set_trusted_test_origin(&mut self, v: GString) {
        self.core.set_trusted_test_origin(&v.to_string());
    }

    /// Client e socket principale (dal costruttore della facciata).
    #[func]
    fn setup(&mut self, api: Option<Gd<ApiClientCore>>, sock: Option<Gd<Object>>) {
        if let Some(a) = &api {
            self.core.reset(Some(a.bind().core.clone()));
        }
        self.api = api;
        self.sock = sock;
    }

    /// Nuovo socket principale: rotte e bearer si dimenticano (`api` null: lo stesso client).
    #[func]
    fn reset_with(&mut self, sock: Option<Gd<Object>>, api: Option<Gd<ApiClientCore>>) {
        let client = api.as_ref().map(|a| a.bind().core.clone());
        self.core.reset(client);
        self.sock = sock;
        if api.is_some() {
            self.api = api;
        }
    }

    /// true se il socket ha le credenziali della cell (`cell_origin` e `cell_bearer`).
    #[func]
    fn is_ready(&self) -> bool {
        let c = self.socket_creds();
        self.api.is_some() && self.sock.is_some() && !c.origin.is_empty() && !c.bearer.is_empty()
    }

    #[func]
    fn bind(&mut self, route_key: GString, cell: GString) {
        self.core.bind(&route_key.to_string(), &cell.to_string());
    }

    #[func]
    fn cell_for(&self, route_key: GString) -> GString {
        GString::from(self.core.cell_for(&route_key.to_string()).as_str())
    }

    #[func]
    fn route_key_for(path: GString) -> GString {
        GString::from(core::route_key_for(&path.to_string()).as_str())
    }

    #[func]
    fn valid_origin(cell: GString, origin: GString, host: GString) -> bool {
        core::valid_origin(&cell.to_string(), &origin.to_string(), &host.to_string())
    }

    /// Solo test: true se c'è un bearer per `cell`.
    #[func]
    fn has_credentials(&self, cell: GString) -> bool {
        self.core.has_credentials(&cell.to_string())
    }

    #[func]
    fn queue_route() -> GString {
        GString::from(core::QUEUE_ROUTE)
    }

    #[func]
    fn route_prefixes() -> VarDictionary {
        let mut d = VarDictionary::new();
        for (k, v) in core::ROUTE_PREFIXES {
            d.set(k, v);
        }
        d
    }

    /// Il `Signal` restituito emette una volta l'`ApiResult`.
    #[func]
    fn start_request(&mut self, method: i64, path: GString, body: Variant, route_key: GString) -> Signal {
        crate::core::log::logger();
        let cells = self.core.clone();
        let sock = self.socket_creds();
        let (path, route_key, body) = (path.to_string(), route_key.to_string(), body_of(&body));
        let (id, signal) = api_operation(self.api.as_ref().map(|a| a.instance_id()));
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let out = cells.request(Method::from_godot(method), &path, body, &route_key, &sock).await;
                tx.send(id, EventPayload::Api(Box::new(out)));
            },
            EventPayload::Api(Box::new(endstep_core::net::api_client::ApiOutcome { error: "network".into(), ..Default::default() })),
        );
        signal
    }

    /// La coda (`/api/queue`): unico punto per POST, DELETE e GET. `cells` null: solo il gateway.
    #[func]
    fn start_queue_request(api: Gd<ApiClientCore>, cells: Option<Gd<CellApiCore>>, method: i64, body: Variant) -> Signal {
        crate::core::log::logger();
        let client = api.bind().core.clone();
        let (cells_core, sock) = match &cells {
            Some(c) => (Some(c.bind().core.clone()), c.bind().socket_creds()),
            None => (None, SocketCreds::default()),
        };
        let body = body_of(&body);
        let (id, signal) = api_operation(Some(api.instance_id()));
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let out = core::queue_request(&client, cells_core.as_deref(), Method::from_godot(method), body, &sock).await;
                tx.send(id, EventPayload::Api(Box::new(out)));
            },
            EventPayload::Api(Box::new(endstep_core::net::api_client::ApiOutcome { error: "network".into(), ..Default::default() })),
        );
        signal
    }
}
