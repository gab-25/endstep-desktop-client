use super::seat_info::SeatInfo;
use super::{gstr, gstrings};
use crate::convert::{dictionary_to_json, json_to_dictionary};
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Tavolo (lobby) (sostituisce `table_info.gd`). Il codice d'invito è un segreto: mai nei log.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct TableInfo {
    #[var]
    pub id: GString,
    #[var]
    pub name: GString,
    #[var]
    pub status: GString,
    #[var]
    pub is_private: bool,
    #[var]
    pub invite_code: GString,
    #[var]
    pub host_user_id: GString,
    #[var]
    pub config: VarDictionary,
    #[var]
    pub visibility: GString,
    #[var]
    pub ready: Array<GString>,
    #[var]
    pub match_id: GString,
    #[var]
    pub deck_format: VarDictionary,
    #[var]
    pub seats: Array<Gd<SeatInfo>>,
    #[var]
    pub cell: GString,
    #[var]
    pub raw: VarDictionary,
}

/// Il sotto-dizionario `key` di `d` (lo stesso oggetto, come in GDScript), o uno nuovo vuoto.
fn sub_dict(d: &VarDictionary, key: &str) -> VarDictionary {
    d.get(key).and_then(|v| v.try_to::<VarDictionary>().ok()).unwrap_or_default()
}

#[godot_api]
impl TableInfo {
    #[func]
    fn from_dict(d: VarDictionary) -> Gd<TableInfo> {
        let t = core::TableInfo::from_value(&dictionary_to_json(&d));
        let seats: Array<Gd<SeatInfo>> =
            t.seats.iter().map(|s| SeatInfo::from_core(s, json_to_dictionary(&s.raw))).collect();
        let config = sub_dict(&d, "config");
        let deck_format = sub_dict(&d, "deckFormat");
        Gd::from_init_fn(|_| TableInfo {
            id: gstr(&t.id),
            name: gstr(&t.name),
            status: gstr(&t.status),
            is_private: t.is_private,
            invite_code: gstr(&t.invite_code),
            host_user_id: gstr(&t.host_user_id),
            config,
            visibility: gstr(&t.visibility),
            ready: gstrings(&t.ready),
            match_id: gstr(&t.match_id),
            deck_format,
            seats,
            cell: gstr(&t.cell),
            raw: d,
        })
    }

    #[func]
    fn is_host(&self, user_id: GString) -> bool {
        !user_id.is_empty() && user_id == self.host_user_id
    }

    /// true se `user_id` ha un posto (non un bot).
    #[func]
    fn has_seat(&self, user_id: GString) -> bool {
        !user_id.is_empty()
            && self.seats.iter_shared().any(|s| {
                let s = s.bind();
                !s.is_bot && s.user_id == user_id
            })
    }

    #[func]
    fn is_ready(&self, user_id: GString) -> bool {
        !user_id.is_empty() && self.ready.contains(&user_id)
    }
}
