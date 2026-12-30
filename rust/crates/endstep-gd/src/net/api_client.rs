//! `ApiClientCore`: nucleo di `ApiClient` (la facciata `api_client.gd` resta per il default
//! `body = null` di `request` e perché i test la estendono con dei fake).

use super::api_result::ApiResult;
use super::cookie_jar::CookieJar;
use super::transport;
use crate::convert::variant_to_json;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::net::api_client::{ApiRequest, Body, execute, full_url};
use endstep_core::net::http::Method;
use endstep_core::runtime::EventPayload;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = Node)]
pub struct ApiClientCore {
    base: Base<Node>,
    #[var]
    pub base_url: GString,
    #[var]
    pub user_agent: GString,
    #[var]
    pub jar: Gd<CookieJar>,
    /// Richieste partite e senza esito.
    #[var]
    pub in_flight: i64,
}

#[godot_api]
impl INode for ApiClientCore {
    fn init(base: Base<Node>) -> Self {
        ApiClientCore {
            base,
            base_url: GString::from("https://endstep.cc"),
            user_agent: GString::from("EndstepDesktop/0"),
            jar: CookieJar::with(Default::default()),
            in_flight: 0,
        }
    }
}

fn body_of(v: &Variant) -> Body {
    match v.get_type() {
        VariantType::NIL => Body::None,
        VariantType::STRING | VariantType::STRING_NAME => Body::Text(v.to_string()),
        _ => Body::Json(variant_to_json(v)),
    }
}

#[godot_api]
impl ApiClientCore {
    #[signal]
    fn protocol_error(r#where: GString, detail: GString);

    #[constant]
    const TIMEOUT_MS: i64 = 30000;

    /// Avvia la richiesta: il `Signal` restituito emette una volta l'`ApiResult`.
    #[func]
    fn start_request(&mut self, method: i64, path: GString, body: Variant, bearer: GString) -> Signal {
        crate::core::log::logger();
        let base_url = self.base_url.to_string();
        let path = path.to_string();
        let bearer = bearer.to_string();
        let url = full_url(&base_url, &path);
        let cookie_header = if bearer.is_empty() { self.jar.bind().inner.header_for(&url, super::unix_now()) } else { String::new() };
        let req = ApiRequest { method: Method::from_godot(method), path, body: body_of(&body), bearer, cookie_header };
        let ua = self.user_agent.to_string();
        self.in_flight += 1;
        let client_id = self.base().instance_id();
        let (id, signal) = new_operation(move |payload| {
            let EventPayload::Api(outcome) = payload else { return Variant::nil() };
            if let Ok(mut client) = Gd::<ApiClientCore>::try_from_instance_id(client_id) {
                let mut jar = {
                    let mut c = client.bind_mut();
                    c.in_flight -= 1;
                    c.jar.clone()
                };
                if !outcome.set_cookie_lines.is_empty() {
                    CookieJar::store_lines(&mut jar, &outcome.url, &outcome.set_cookie_lines);
                }
                if let Some((w, d)) = &outcome.protocol_error {
                    client.emit_signal("protocol_error", &[w.to_variant(), d.to_variant()]);
                }
            }
            ApiResult::from_outcome(&outcome).to_variant()
        });
        with_runtime(|rt| {
            let tx = rt.sender();
            let t = transport();
            rt.spawn(async move {
                let outcome = execute(t.as_ref(), &base_url, &ua, req).await;
                tx.send(id, EventPayload::Api(Box::new(outcome)));
            });
        });
        signal
    }
}
