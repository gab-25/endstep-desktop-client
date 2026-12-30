//! `DeckTextCore`: nucleo di `DeckText` (la facciata `deck_text.gd` tiene le costanti).

use crate::protocol::models::deck::Deck;
use crate::protocol::models::deck_card::DeckCard;
use endstep_core::decks::deck_text::{self as core, Parsed};
use godot::prelude::*;

pub fn parsed_to_dict(p: &Parsed) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("main", &DeckCard::list_from_core(&p.main).to_variant());
    d.set("sideboard", &DeckCard::list_from_core(&p.sideboard).to_variant());
    let cmd: VarArray = p.commanders.iter().map(|n| n.to_variant()).collect();
    d.set("commanders", &cmd.to_variant());
    d.set("companion", p.companion.as_str());
    d.set("name", p.name.as_str());
    let errors: VarArray = p
        .errors
        .iter()
        .map(|(line, text)| {
            let mut e = VarDictionary::new();
            e.set("line", *line);
            e.set("text", text.as_str());
            e.to_variant()
        })
        .collect();
    d.set("errors", &errors.to_variant());
    d
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct DeckTextCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl DeckTextCore {
    #[func]
    fn parse(text: GString) -> VarDictionary {
        parsed_to_dict(&core::parse(&text.to_string()))
    }

    #[func]
    fn export(deck: Gd<Deck>, kind: GString) -> GString {
        GString::from(core::export(&deck.bind().to_core(), &kind.to_string()).as_str())
    }

    #[func]
    fn link_source(url: GString) -> GString {
        GString::from(core::link_source(&url.to_string()).as_str())
    }

    #[func]
    fn nothing_read() -> GString {
        GString::from(core::NOTHING_READ)
    }

    #[func]
    fn kinds() -> VarArray {
        core::KINDS.iter().map(|k| k.to_variant()).collect()
    }

    #[func]
    fn link_sources() -> VarDictionary {
        let mut d = VarDictionary::new();
        for (k, v) in core::LINK_SOURCES {
            d.set(k, v);
        }
        d
    }
}
