//! Client REST condiviso dal core: indirizzo, user agent, cookie jar e trasporto. Le richieste
//! girano sui task tokio; il jar è dietro un lock e avvisa (`notify`) quando cambia, così lo
//! strato Godot emette `changed` sul thread principale.

use super::api_client::{ApiOutcome, ApiRequest, Body, execute, full_url};
use super::cookie_jar::CookieJar;
use super::http::{Method, Transport};
use crate::runtime::Clock;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

type Notify = Arc<dyn Fn() + Send + Sync>;

#[derive(Default)]
pub struct JarCell {
    jar: Mutex<CookieJar>,
    notify: Mutex<Option<Notify>>,
}

pub type SharedJar = Arc<JarCell>;

impl JarCell {
    pub fn new(jar: CookieJar) -> SharedJar {
        Arc::new(JarCell { jar: Mutex::new(jar), notify: Mutex::new(None) })
    }

    pub fn lock(&self) -> MutexGuard<'_, CookieJar> {
        self.jar.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn set_notify(&self, f: Notify) {
        *self.notify.lock().unwrap_or_else(|e| e.into_inner()) = Some(f);
    }

    /// Salva le righe `Set-Cookie`; con `notify` avvisa chi ascolta se il jar è cambiato.
    pub fn store_lines(&self, url: &str, lines: &[String], now: f64, notify: bool) -> bool {
        let changed = self.lock().store_from_headers(url, lines, now);
        if changed && notify {
            let f = self.notify.lock().unwrap_or_else(|e| e.into_inner()).clone();
            if let Some(f) = f {
                f();
            }
        }
        changed
    }
}

pub struct Client {
    base_url: Mutex<String>,
    user_agent: Mutex<String>,
    jar: Mutex<SharedJar>,
    transport: Arc<dyn Transport>,
    clock: Arc<dyn Clock>,
    in_flight: AtomicI64,
}

impl Client {
    pub fn new(transport: Arc<dyn Transport>, clock: Arc<dyn Clock>) -> Arc<Client> {
        Arc::new(Client {
            base_url: Mutex::new("https://endstep.cc".into()),
            user_agent: Mutex::new("EndstepDesktop/0".into()),
            jar: Mutex::new(JarCell::new(CookieJar::default())),
            transport,
            clock,
            in_flight: AtomicI64::new(0),
        })
    }

    pub fn base_url(&self) -> String {
        self.base_url.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn set_base_url(&self, v: &str) {
        *self.base_url.lock().unwrap_or_else(|e| e.into_inner()) = v.into();
    }

    pub fn user_agent(&self) -> String {
        self.user_agent.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn set_user_agent(&self, v: &str) {
        *self.user_agent.lock().unwrap_or_else(|e| e.into_inner()) = v.into();
    }

    pub fn jar(&self) -> SharedJar {
        self.jar.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn set_jar(&self, jar: SharedJar) {
        *self.jar.lock().unwrap_or_else(|e| e.into_inner()) = jar;
    }

    pub fn clock(&self) -> &Arc<dyn Clock> {
        &self.clock
    }

    pub fn in_flight(&self) -> i64 {
        self.in_flight.load(Ordering::SeqCst)
    }

    /// Da chiamare quando la richiesta parte (sincrono, prima di avviare il task).
    pub fn begin(&self) {
        self.in_flight.fetch_add(1, Ordering::SeqCst);
    }

    /// Richiesta con i cookie del jar (senza `bearer`) e salvataggio dei `Set-Cookie`.
    pub async fn request(&self, method: Method, path: &str, body: Body, bearer: &str) -> ApiOutcome {
        let base = self.base_url();
        let url = full_url(&base, path);
        let jar = self.jar();
        let now = self.clock.unix_secs();
        let cookie_header = if bearer.is_empty() { jar.lock().header_for(&url, now) } else { String::new() };
        let req = ApiRequest { method, path: path.into(), body, bearer: bearer.into(), cookie_header };
        let out = execute(self.transport.as_ref(), &base, &self.user_agent(), req).await;
        if !out.set_cookie_lines.is_empty() {
            jar.store_lines(&out.url, &out.set_cookie_lines, self.clock.unix_secs(), true);
        }
        out
    }

    /// Come `request`, chiudendo il conteggio aperto da `begin` (anche se il task va in panic).
    pub async fn request_counted(&self, method: Method, path: &str, body: Body, bearer: &str) -> ApiOutcome {
        struct Done<'a>(&'a AtomicI64);
        impl Drop for Done<'_> {
            fn drop(&mut self) {
                self.0.fetch_sub(1, Ordering::SeqCst);
            }
        }
        let _done = Done(&self.in_flight);
        self.request(method, path, body, bearer).await
    }
}
