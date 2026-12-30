//! `ApiClientCore`: nucleo di `ApiClient` (la facciata `api_client.gd` resta per il default
//! `body = null` di `request` e perché i test la estendono con dei fake). Il client vero sta nel
//! core (`Client`), condiviso con `CellApi` e i servizi.

use super::api_result::ApiResult;
use super::cookie_jar::CookieJar;
use super::transport;
use crate::convert::variant_to_json;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::net::api_client::Body;
use endstep_core::net::client::Client;
use endstep_core::net::http::Method;
use endstep_core::runtime::{EventPayload, SystemClock};
use godot::prelude::*;
use std::sync::Arc;

#[derive(GodotClass)]
#[class(base = Node)]
pub struct ApiClientCore {
    base: Base<Node>,
    pub core: Arc<Client>,
    #[allow(dead_code)]
    #[var(get = get_base_url, set = set_base_url)]
    base_url: GString,
    #[allow(dead_code)]
    #[var(get = get_user_agent, set = set_user_agent)]
    user_agent: GString,
    #[var(get = get_jar, set = set_jar)]
    jar: Gd<CookieJar>,
    /// Richieste partite e senza esito.
    #[allow(dead_code)]
    #[var(get = get_in_flight, no_set)]
    in_flight: i64,
}

#[godot_api]
impl INode for ApiClientCore {
    fn init(base: Base<Node>) -> Self {
        let core = Client::new(transport(), Arc::new(SystemClock::default()));
        let mut jar = CookieJar::with(Default::default());
        core.set_jar(CookieJar::listen(&mut jar));
        ApiClientCore { base, core, base_url: GString::new(), user_agent: GString::new(), jar, in_flight: 0 }
    }
}

pub fn body_of(v: &Variant) -> Body {
    match v.get_type() {
        VariantType::NIL => Body::None,
        VariantType::STRING | VariantType::STRING_NAME => Body::Text(v.to_string()),
        _ => Body::Json(variant_to_json(v)),
    }
}

/// Operazione che consegna un `ApiResult`; con `client` emette anche `protocol_error` su di lui.
pub fn api_operation(client: Option<InstanceId>) -> (endstep_core::runtime::TargetId, Signal) {
    new_operation(move |payload| {
        let EventPayload::Api(outcome) = payload else { return ApiResult::from_outcome(&Default::default()).to_variant() };
        if let (Some(id), Some((w, d))) = (client, &outcome.protocol_error)
            && let Ok(mut c) = Gd::<Object>::try_from_instance_id(id)
        {
            c.emit_signal("protocol_error", &[w.to_variant(), d.to_variant()]);
        }
        ApiResult::from_outcome(&outcome).to_variant()
    })
}

#[godot_api]
impl ApiClientCore {
    #[signal]
    fn protocol_error(r#where: GString, detail: GString);

    #[constant]
    const TIMEOUT_MS: i64 = 30000;

    #[func]
    fn get_base_url(&self) -> GString {
        GString::from(self.core.base_url().as_str())
    }

    #[func]
    fn set_base_url(&mut self, v: GString) {
        self.core.set_base_url(&v.to_string());
    }

    #[func]
    fn get_user_agent(&self) -> GString {
        GString::from(self.core.user_agent().as_str())
    }

    #[func]
    fn set_user_agent(&mut self, v: GString) {
        self.core.set_user_agent(&v.to_string());
    }

    #[func]
    fn get_jar(&self) -> Gd<CookieJar> {
        self.jar.clone()
    }

    #[func]
    fn set_jar(&mut self, mut jar: Gd<CookieJar>) {
        self.core.set_jar(CookieJar::listen(&mut jar));
        self.jar = jar;
    }

    #[func]
    fn get_in_flight(&self) -> i64 {
        self.core.in_flight()
    }

    /// Avvia la richiesta: il `Signal` restituito emette una volta l'`ApiResult`.
    #[func]
    fn start_request(&mut self, method: i64, path: GString, body: Variant, bearer: GString) -> Signal {
        crate::core::log::logger();
        let core = self.core.clone();
        let (path, bearer, body) = (path.to_string(), bearer.to_string(), body_of(&body));
        core.begin();
        let (id, signal) = api_operation(Some(self.base().instance_id()));
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                let outcome = core.request_counted(Method::from_godot(method), &path, body, &bearer).await;
                tx.send(id, EventPayload::Api(Box::new(outcome)));
            },
            EventPayload::Api(Box::new(endstep_core::net::api_client::ApiOutcome { error: "network".into(), ..Default::default() })),
        );
        signal
    }
}
