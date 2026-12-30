use super::deck_card::DeckCard;
use super::{gstr, gstrings, strings};
use crate::convert::{dictionary_to_json, json_to_variant};
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Deck dell'utente (sostituisce `deck.gd`).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct Deck {
    #[var]
    pub id: GString,
    #[var]
    pub name: GString,
    #[var]
    pub format: GString,
    #[var]
    pub format_id: GString,
    #[var]
    pub folder_id: GString,
    #[var]
    pub cover: GString,
    #[var]
    pub cover_set_code: GString,
    #[var]
    pub cover_collector_number: GString,
    #[var]
    pub cover_chosen: bool,
    #[var]
    pub updated_at: GString,
    #[var]
    pub card_count: i64,
    #[var]
    pub main: Array<Gd<DeckCard>>,
    #[var]
    pub sideboard: Array<Gd<DeckCard>>,
    #[var]
    pub commanders: Array<GString>,
    #[var]
    pub companion: GString,
    #[var]
    pub complete: bool,
    #[var]
    pub raw: VarDictionary,
}

impl Deck {
    pub fn from_core(k: &core::Deck, raw: VarDictionary) -> Gd<Deck> {
        Gd::from_init_fn(|_| Deck {
            id: gstr(&k.id),
            name: gstr(&k.name),
            format: gstr(&k.format),
            format_id: gstr(&k.format_id),
            folder_id: gstr(&k.folder_id),
            cover: gstr(&k.cover),
            cover_set_code: gstr(&k.cover_set_code),
            cover_collector_number: gstr(&k.cover_collector_number),
            cover_chosen: k.cover_chosen,
            updated_at: gstr(&k.updated_at),
            card_count: k.card_count,
            main: DeckCard::list_from_core(&k.main),
            sideboard: DeckCard::list_from_core(&k.sideboard),
            commanders: gstrings(&k.commanders),
            companion: gstr(&k.companion),
            complete: k.complete,
            raw,
        })
    }

    pub fn to_core(&self) -> core::Deck {
        core::Deck {
            id: self.id.to_string(),
            name: self.name.to_string(),
            format: self.format.to_string(),
            format_id: self.format_id.to_string(),
            folder_id: self.folder_id.to_string(),
            cover: self.cover.to_string(),
            cover_set_code: self.cover_set_code.to_string(),
            cover_collector_number: self.cover_collector_number.to_string(),
            cover_chosen: self.cover_chosen,
            updated_at: self.updated_at.to_string(),
            card_count: self.card_count,
            main: DeckCard::list_to_core(&self.main),
            sideboard: DeckCard::list_to_core(&self.sideboard),
            commanders: strings(&self.commanders),
            companion: self.companion.to_string(),
            complete: self.complete,
            raw: dictionary_to_json(&self.raw),
        }
    }
}

#[godot_api]
impl Deck {
    #[func]
    fn from_dict(d: VarDictionary) -> Gd<Deck> {
        let core = core::Deck::from_value(&dictionary_to_json(&d));
        Deck::from_core(&core, d)
    }

    /// Copie nella zona `"main"` o `"sideboard"` (0 per le altre).
    #[func]
    fn count(&self, zone: GString) -> i64 {
        let list = match zone.to_string().as_str() {
            "main" => &self.main,
            "sideboard" => &self.sideboard,
            _ => return 0,
        };
        list.iter_shared().fold(0i64, |n, c| n.saturating_add(c.bind().count))
    }

    /// Corpo completo di `POST /api/decks` e `PUT /api/decks/{id}`.
    #[func]
    fn to_payload(&self) -> VarDictionary {
        json_to_variant(&self.to_core().to_payload()).to()
    }
}
