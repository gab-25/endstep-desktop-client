//! `ReplayFile` (sostituisce `replay.gd`).

use crate::convert::json_to_dictionary;
use crate::protocol::patch::patch_apply;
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

    /// Uno stato per ogni frame `key` o `diff`, in ordine (sui tipi Godot, come `replay.gd`).
    #[func]
    fn states(&self) -> Array<Gd<GameState>> {
        let mut out = Array::new();
        let mut current: Option<VarDictionary> = None;
        for f in self.frames.iter_shared() {
            match f.get("k").map(|k| k.to_string()).as_deref() {
                Some("key") => match f.get("state").and_then(|s| s.try_to::<VarDictionary>().ok()) {
                    Some(s) => current = Some(s),
                    None => continue,
                },
                Some("diff") => {
                    let (Some(cur), Some(p)) = (current.as_ref(), f.get("patch").and_then(|p| p.try_to::<VarDictionary>().ok()))
                    else {
                        continue;
                    };
                    current = patch_apply(&cur.to_variant(), &p).try_to::<VarDictionary>().ok();
                }
                _ => continue,
            }
            if let Some(g) = current.clone().and_then(GameState::build) {
                out.push(&g);
            }
        }
        out
    }
}
