use super::gstr;
use crate::convert::dictionary_to_json;
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Posto di un tavolo (sostituisce `seat_info.gd`).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct SeatInfo {
    #[var]
    pub index: i64,
    #[var]
    pub user_id: GString,
    #[var]
    pub username: GString,
    #[var]
    pub is_bot: bool,
    #[var]
    pub deck_id: GString,
    #[var]
    pub deck_name: GString,
    #[var]
    pub is_host: bool,
    #[var]
    pub raw: VarDictionary,
}

impl SeatInfo {
    pub fn from_core(s: &core::SeatInfo, raw: VarDictionary) -> Gd<SeatInfo> {
        Gd::from_init_fn(|_| SeatInfo {
            index: s.index,
            user_id: gstr(&s.user_id),
            username: gstr(&s.username),
            is_bot: s.is_bot,
            deck_id: gstr(&s.deck_id),
            deck_name: gstr(&s.deck_name),
            is_host: s.is_host,
            raw,
        })
    }
}

#[godot_api]
impl SeatInfo {
    #[func]
    fn from_dict(d: VarDictionary) -> Gd<SeatInfo> {
        let core = core::SeatInfo::from_value(&dictionary_to_json(&d));
        SeatInfo::from_core(&core, d)
    }
}
