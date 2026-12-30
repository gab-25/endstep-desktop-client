//! `CardCatalogCore`: batch, nomi doppi, URL ammessi, file dei metadati, indice delle immagini su
//! disco e download per l'autoload `CardCatalog` (che resta GDScript per coda, segnali e texture).

use crate::convert::{array_items, json_to_variant, variant_to_json};
use crate::net::api_result::ApiResult;
use crate::runtime::{new_operation, with_runtime};
use endstep_core::runtime::EventPayload;
use endstep_core::services::card_catalog::{self as core, DiskIndex, InfoFile};
use godot::classes::ProjectSettings;
use godot::prelude::*;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

fn global(path: &GString) -> PathBuf {
    PathBuf::from(ProjectSettings::singleton().globalize_path(path).to_string())
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct CardCatalogCore {
    base: Base<RefCounted>,
    disk: Option<DiskIndex>,
}

#[godot_api]
impl CardCatalogCore {
    #[func]
    fn batch_path(names: Variant) -> GString {
        let names: Vec<String> = array_items(&names).iter().map(|n| n.to_string()).collect();
        GString::from(core::batch_path(&names).as_str())
    }

    /// `{answered, unexpected, found: [[nome, carta], …]}`.
    #[func]
    fn parse_batch(r: Gd<ApiResult>) -> VarDictionary {
        let r = r.bind();
        let a = core::parse_batch(r.ok, &variant_to_json(&r.data));
        let found: VarArray = a
            .found
            .iter()
            .map(|(n, c)| [n.to_variant(), json_to_variant(c)].into_iter().collect::<VarArray>().to_variant())
            .collect();
        let mut d = VarDictionary::new();
        d.set("answered", a.answered);
        d.set("unexpected", a.unexpected);
        d.set("found", &found.to_variant());
        d
    }

    /// Faccia "A" di "A // B", "" se non è un nome doppio.
    #[func]
    fn front_face(full: GString) -> GString {
        GString::from(core::front_face(&full.to_string()).unwrap_or_default().as_str())
    }

    #[func]
    fn url_allowed(url: GString, hosts: Variant, require_https: bool) -> bool {
        let hosts: Vec<String> = array_items(&hosts).iter().map(|h| h.to_string()).collect();
        core::url_allowed(&url.to_string(), &hosts, require_https)
    }

    /// Voci valide `[[nome, carta, t], …]` del file dei metadati.
    #[func]
    fn load_info(path: GString, now: f64, ttl: f64) -> VarArray {
        InfoFile { path: global(&path), ttl }
            .load(now)
            .iter()
            .map(|(n, c, t)| [n.to_variant(), json_to_variant(c), t.to_variant()].into_iter().collect::<VarArray>().to_variant())
            .collect()
    }

    /// Riscrive il file dei metadati con le voci `[[nome, carta, t], …]` non scadute.
    #[func]
    fn save_info(path: GString, entries: Variant, now: f64, ttl: f64) {
        let list: Vec<(String, serde_json::Value, f64)> = array_items(&entries)
            .iter()
            .filter_map(|e| {
                let parts = array_items(e);
                Some((parts.first()?.to_string(), variant_to_json(parts.get(1)?), parts.get(2)?.try_to::<f64>().ok()?))
            })
            .collect();
        InfoFile { path: global(&path), ttl }.save(&list, now);
    }

    /// Apre (una volta) l'indice delle immagini nella cartella `dir`.
    #[func]
    fn open_disk(&mut self, dir: GString) {
        if self.disk.is_none() {
            self.disk = Some(DiskIndex::open(&global(&dir)));
        }
    }

    #[func]
    fn disk_touch(&mut self, file: GString) {
        if let Some(d) = self.disk.as_mut() {
            d.touch(&file.to_string());
        }
    }

    #[func]
    fn disk_store(&mut self, file: GString, body: PackedByteArray, max_bytes: i64) {
        if let Some(d) = self.disk.as_mut() {
            d.store(&file.to_string(), body.as_slice(), max_bytes);
        }
    }

    #[func]
    fn disk_save(&mut self) {
        if let Some(d) = self.disk.as_mut() {
            d.save();
        }
    }

    /// `{u, s}` di un file dell'indice, `{}` se assente.
    #[func]
    fn disk_entry(&self, file: GString) -> VarDictionary {
        let mut out = VarDictionary::new();
        if let Some((u, s)) = self.disk.as_ref().and_then(|d| d.entry(&file.to_string())) {
            out.set("u", u);
            out.set("s", s);
        }
        out
    }

    #[func]
    fn disk_total(&self) -> i64 {
        self.disk.as_ref().map(|d| d.total()).unwrap_or(0)
    }

    /// Il `Signal` emette i byte dell'immagine, o `null` se il download non riesce.
    #[func]
    fn start_download(url: GString) -> Signal {
        let url = url.to_string();
        let slot: Arc<Mutex<Option<Vec<u8>>>> = Arc::default();
        let read = slot.clone();
        let (id, signal) = new_operation(move |_| {
            read.lock().unwrap_or_else(|e| e.into_inner()).take().map(|b| PackedByteArray::from(b.as_slice()).to_variant()).unwrap_or_default()
        });
        let tx = with_runtime(|rt| rt.sender());
        crate::runtime::spawn_operation(
            id,
            async move {
                *slot.lock().unwrap_or_else(|e| e.into_inner()) = core::download(&url).await;
                tx.send(id, EventPayload::OperationDone(serde_json::Value::Null));
            },
            EventPayload::OperationDone(serde_json::Value::Null),
        );
        signal
    }
}
