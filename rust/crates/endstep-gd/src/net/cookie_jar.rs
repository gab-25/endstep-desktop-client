//! `CookieJar` (sostituisce `cookie_jar.gd`). Si salva cifrato con la chiave del runtime.

use super::unix_now;
use crate::runtime::with_runtime;
use endstep_core::net::cookie_jar as core;
use godot::classes::ProjectSettings;
use godot::prelude::*;
use std::path::PathBuf;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct CookieJar {
    base: Base<RefCounted>,
    pub inner: core::CookieJar,
}

fn global(path: &GString) -> PathBuf {
    PathBuf::from(ProjectSettings::singleton().globalize_path(path).to_string())
}

impl CookieJar {
    pub fn with(inner: core::CookieJar) -> Gd<CookieJar> {
        Gd::from_init_fn(|base| CookieJar { base, inner })
    }

    /// Salva le righe `Set-Cookie` ed emette `changed` fuori dal borrow (chi ascolta può
    /// richiamare il jar, per esempio per salvarlo).
    pub fn store_lines(jar: &mut Gd<CookieJar>, url: &str, lines: &[String]) {
        let changed = jar.bind_mut().inner.store_from_headers(url, lines, unix_now());
        if changed {
            jar.emit_signal("changed", &[]);
        }
    }
}

#[godot_api]
impl CookieJar {
    /// Emesso da `store_from_headers` solo se un cookie è stato aggiunto, cambiato o cancellato.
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
        let changed = self.inner.store_from_headers(&url.to_string(), &lines, unix_now());
        if changed {
            self.base_mut().emit_signal("changed", &[]);
        }
    }

    #[func]
    fn header_for(&self, url: GString) -> GString {
        GString::from(self.inner.header_for(&url.to_string(), unix_now()).as_str())
    }

    #[func]
    fn copy(&self) -> Gd<CookieJar> {
        CookieJar::with(self.inner.clone())
    }

    #[func]
    fn clear(&mut self) {
        self.inner.clear();
    }

    #[func]
    fn is_empty(&self) -> bool {
        self.inner.is_empty()
    }

    #[func]
    fn save(&self, path: GString) {
        let key = with_runtime(|rt| rt.config().jar_key);
        if self.inner.save(&global(&path), &key, unix_now()).is_err() {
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
