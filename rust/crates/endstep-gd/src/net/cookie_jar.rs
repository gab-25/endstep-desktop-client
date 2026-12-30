//! `CookieJar` (sostituisce `cookie_jar.gd`). Il jar vero sta nel core (`SharedJar`), condiviso con
//! le richieste che girano sui task di rete; quando una di queste lo cambia, `changed` arriva qui
//! sul thread principale. Si salva cifrato con la chiave del runtime.

use super::unix_now;
use crate::runtime::{register_target, unregister_target, with_runtime};
use endstep_core::net::client::{JarCell, SharedJar};
use endstep_core::net::cookie_jar as core;
use endstep_core::runtime::{EventPayload, TargetId};
use godot::classes::ProjectSettings;
use godot::prelude::*;
use std::path::PathBuf;
use std::sync::Arc;

#[derive(GodotClass)]
#[class(base = RefCounted)]
pub struct CookieJar {
    base: Base<RefCounted>,
    pub shared: SharedJar,
    target: Option<TargetId>,
}

#[godot_api]
impl IRefCounted for CookieJar {
    fn init(base: Base<RefCounted>) -> Self {
        CookieJar { base, shared: JarCell::new(core::CookieJar::default()), target: None }
    }
}

impl Drop for CookieJar {
    fn drop(&mut self) {
        if let Some(t) = self.target.take() {
            unregister_target(t);
        }
    }
}

fn global(path: &GString) -> PathBuf {
    PathBuf::from(ProjectSettings::singleton().globalize_path(path).to_string())
}

impl CookieJar {
    pub fn with(inner: core::CookieJar) -> Gd<CookieJar> {
        Gd::from_init_fn(|base| CookieJar { base, shared: JarCell::new(inner), target: None })
    }

    /// Collega il jar agli eventi del core: i cambi fatti dai task di rete emettono `changed`.
    pub fn listen(jar: &mut Gd<CookieJar>) -> SharedJar {
        if jar.bind().target.is_none() {
            let id = jar.instance_id();
            let target = register_target(Box::new(move |payload| {
                if matches!(payload, EventPayload::JarChanged)
                    && let Ok(mut j) = Gd::<CookieJar>::try_from_instance_id(id)
                {
                    j.emit_signal("changed", &[]);
                }
                true
            }));
            let tx = with_runtime(|rt| rt.sender());
            jar.bind().shared.set_notify(Arc::new(move || tx.send(target, EventPayload::JarChanged)));
            jar.bind_mut().target = Some(target);
        }
        jar.bind().shared.clone()
    }
}

#[godot_api]
impl CookieJar {
    /// Emesso solo se un cookie è stato aggiunto, cambiato o cancellato.
    #[signal]
    fn changed();

    #[func]
    fn parse_url(url: GString) -> VarDictionary {
        let u = core::parse_url(&url.to_string());
        let mut d = VarDictionary::new();
        d.set("scheme", u.scheme.as_str());
        d.set("host", u.host.as_str());
        d.set("port", u.port);
        d.set("path", u.path.as_str());
        d
    }

    #[func]
    fn store_from_headers(&mut self, url: GString, headers: PackedStringArray) {
        let lines: Vec<String> = headers.as_slice().iter().map(|h| h.to_string()).collect();
        if self.shared.store_lines(&url.to_string(), &lines, unix_now(), false) {
            self.base_mut().emit_signal("changed", &[]);
        }
    }

    #[func]
    fn header_for(&self, url: GString) -> GString {
        GString::from(self.shared.lock().header_for(&url.to_string(), unix_now()).as_str())
    }

    #[func]
    fn copy(&self) -> Gd<CookieJar> {
        CookieJar::with(self.shared.lock().clone())
    }

    #[func]
    fn clear(&mut self) {
        self.shared.lock().clear();
    }

    #[func]
    fn is_empty(&self) -> bool {
        self.shared.lock().is_empty()
    }

    #[func]
    fn save(&self, path: GString) {
        crate::core::log::logger();
        let key = with_runtime(|rt| rt.config().jar_key);
        if self.shared.lock().save(&global(&path), &key, unix_now()).is_err() {
            endstep_core::log::warn("cookie jar: salvataggio non riuscito", None);
        }
    }

    #[func]
    fn load(path: GString) -> Gd<CookieJar> {
        crate::core::log::logger();
        let key = with_runtime(|rt| rt.config().jar_key);
        CookieJar::with(core::CookieJar::load(&global(&path), &key, unix_now()))
    }
}
