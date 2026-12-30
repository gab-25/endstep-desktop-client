//! `FormatsCore`: nucleo di `Formats` (la facciata `formats.gd` tiene le costanti come variabili
//! statiche lette da qui, senza duplicare i dati).

use crate::convert::json_to_variant;
use crate::protocol::models::deck::Deck;
use endstep_core::protocol::formats;
use godot::prelude::*;

fn list(items: impl Iterator<Item = formats::Format>) -> VarArray {
    items.map(|f| json_to_variant(&formats::format_value(&f))).collect()
}

fn strs(items: &[&str]) -> VarArray {
    items.iter().map(|s| s.to_variant()).collect()
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct FormatsCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl FormatsCore {
    #[func]
    fn all() -> VarArray {
        list(formats::ALL.iter().copied())
    }

    #[func]
    fn deck_formats() -> VarArray {
        list(formats::deck_formats().into_iter())
    }

    #[func]
    fn casual() -> GString {
        GString::from(formats::CASUAL)
    }

    #[func]
    fn no_deck_format_ids() -> VarArray {
        strs(&formats::NO_DECK_FORMAT_IDS)
    }

    #[func]
    fn commander_format_ids() -> VarArray {
        strs(&formats::COMMANDER_FORMAT_IDS)
    }

    #[func]
    fn table_kinds() -> VarArray {
        strs(&formats::TABLE_KINDS)
    }

    #[func]
    fn label(bucket: GString, format_id: GString) -> GString {
        GString::from(&formats::label(&bucket.to_string(), &format_id.to_string()))
    }

    #[func]
    fn deck_label(bucket: GString, format_id: GString) -> GString {
        GString::from(&formats::deck_label(&bucket.to_string(), &format_id.to_string()))
    }

    #[func]
    fn deck_fits_table(deck: Option<Gd<Deck>>, bucket: GString, format_id: GString) -> bool {
        let pair = deck.map(|d| {
            let d = d.bind();
            (d.format.to_string(), d.format_id.to_string())
        });
        formats::deck_fits_table(
            pair.as_ref().map(|(b, f)| (b.as_str(), f.as_str())),
            &bucket.to_string(),
            &format_id.to_string(),
        )
    }

    /// Copia nuova a ogni chiamata, modificabile.
    #[func]
    fn table_config(kind: GString, format_id: GString) -> VarDictionary {
        json_to_variant(&formats::table_config(&kind.to_string(), &format_id.to_string())).to()
    }
}
