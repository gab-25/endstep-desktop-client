//! `ReplayFile` (sostituisce `replay.gd`).

use crate::convert::{json_to_dictionary, variant_to_json};
use crate::protocol::models::game_state::GameState;
use endstep_core::protocol::replay as core;
use godot::classes::FileAccess;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct ReplayFile {
    #[var]
    pub header: VarDictionary,
    #[var]
    pub frames: Array<VarDictionary>,
}

#[godot_api]
impl ReplayFile {
    /// `null` se il file non è un replay valido.
    #[func]
    fn load(path: GString) -> Option<Gd<ReplayFile>> {
        ReplayFile::from_bytes(FileAccess::get_file_as_bytes(&path))
    }

    #[func]
    fn from_bytes(bytes: PackedByteArray) -> Option<Gd<ReplayFile>> {
        let r = core::ReplayFile::from_bytes(bytes.as_slice())?;
        let header = json_to_dictionary(&r.header);
        let frames: Array<VarDictionary> = r.frames.iter().map(json_to_dictionary).collect();
        Some(Gd::from_init_fn(|_| ReplayFile { header, frames }))
    }

    /// Uno stato per ogni frame `key` o `diff`, in ordine.
    #[func]
    fn states(&self) -> Array<Gd<GameState>> {
        let frames: Vec<serde_json::Value> =
            self.frames.iter_shared().map(|f| variant_to_json(&f.to_variant())).collect();
        core::state_values(&frames)
            .iter()
            .filter_map(|v| GameState::build(json_to_dictionary(v)))
            .collect()
    }
}
