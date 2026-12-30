//! `FormatChoicesCore`: nucleo di `FormatChoices` (la facciata `format_choices.gd` resta per i
//! default `server = []`). `find`, `catalog_entry` e `filter` restituiscono le voci originali.

use crate::convert::{array_items, array_values, json_to_variant, variant_to_json};
use crate::protocol::models::deck::Deck;
use endstep_core::decks::format_choices as core;
use godot::prelude::*;
use serde_json::Value;

/// Gli elenchi arrivano come `Variant`: possono essere array tipizzati (vedi `array_items`).
fn values(list: &Variant) -> Vec<Value> {
    array_values(list)
}

fn dicts(list: &Variant) -> Vec<VarDictionary> {
    array_items(list).into_iter().filter_map(|v| v.try_to::<VarDictionary>().ok()).collect()
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct FormatChoicesCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl FormatChoicesCore {
    #[func]
    fn choices(server: Variant) -> VarArray {
        core::choices(&values(&server)).iter().map(json_to_variant).collect()
    }

    #[func]
    fn is_commander(entry: VarDictionary) -> bool {
        core::is_commander(&variant_to_json(&entry.to_variant()))
    }

    #[func]
    fn find(list: Variant, label: GString) -> VarDictionary {
        dicts(&list)
            .into_iter()
            .find(|d| d.get("label").map(|l| l.to_string() == label.to_string()).unwrap_or(false))
            .unwrap_or_default()
    }

    #[func]
    fn deck_label(bucket: GString, format_id: GString, server: Variant) -> GString {
        GString::from(core::deck_label(&bucket.to_string(), &format_id.to_string(), &values(&server)).as_str())
    }

    #[func]
    fn is_static(format_id: GString) -> bool {
        core::is_static(&format_id.to_string())
    }

    #[func]
    fn catalog_entry(server: Variant, format_id: GString) -> VarDictionary {
        dicts(&server)
            .into_iter()
            .find(|d| d.get("id").map(|i| i.to_string() == format_id.to_string()).unwrap_or(false))
            .unwrap_or_default()
    }

    #[func]
    fn has_companion(server: Variant, format_id: GString) -> bool {
        core::has_companion(&values(&server), &format_id.to_string())
    }

    #[func]
    fn recent(decks: Variant, server: Variant) -> VarArray {
        let list: Vec<core::DeckFormat> = array_items(&decks)
            .into_iter()
            .filter_map(|v| v.try_to::<Gd<Deck>>().ok())
            .map(|d| {
                let d = d.bind();
                core::DeckFormat {
                    bucket: d.format.to_string(),
                    format_id: d.format_id.to_string(),
                    updated_at: d.updated_at.to_string(),
                }
            })
            .collect();
        core::recent(&list, &values(&server)).iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn filter(list: Variant, q: GString) -> VarArray {
        let items = array_items(&list);
        let vals: Vec<Value> = items.iter().map(variant_to_json).collect();
        core::filter_indices(&vals, &q.to_string()).into_iter().filter_map(|i| items.get(i).cloned()).collect()
    }

    #[func]
    fn descriptions() -> VarDictionary {
        let mut d = VarDictionary::new();
        for (k, v) in core::DESCRIPTIONS {
            d.set(k, v);
        }
        d
    }

    #[func]
    fn other_ids() -> VarArray {
        core::OTHER_IDS.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn table_ids() -> VarArray {
        core::TABLE_IDS.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn commander_profiles() -> VarArray {
        core::COMMANDER_PROFILES.iter().map(|s| s.to_variant()).collect()
    }

    #[func]
    fn fixed() -> VarDictionary {
        let mut d = VarDictionary::new();
        for (bucket, group, desc) in core::FIXED {
            let pair: VarArray = [group.to_variant(), desc.to_variant()].into_iter().collect();
            d.set(bucket, &pair.to_variant());
        }
        d
    }
}
