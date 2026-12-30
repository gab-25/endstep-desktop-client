//! `DeckDraftCore`: i calcoli di `DeckDraft` (pile, curva, conteggi). La facciata `deck_draft.gd`
//! tiene la bozza e le modifiche sul posto degli oggetti mostrati dall'editor.

use crate::convert::{array_items, json_to_dictionary, variant_to_json};
use crate::protocol::models::deck_card::DeckCard;
use endstep_core::decks::deck_draft as core;
use godot::prelude::*;
use serde_json::Value;
use std::collections::HashMap;

/// Carte di un elenco (anche `Array[DeckCard]`) come oggetti e come `(nome, copie)`.
fn cards_of(list: &Variant) -> (Vec<Gd<DeckCard>>, Vec<(String, i64)>) {
    let objs: Vec<Gd<DeckCard>> = array_items(list).into_iter().filter_map(|v| v.try_to::<Gd<DeckCard>>().ok()).collect();
    let pairs = objs
        .iter()
        .map(|c| {
            let c = c.bind();
            (c.name.to_string(), c.count)
        })
        .collect();
    (objs, pairs)
}

/// `info(nome)` del chiamante, chiamato una volta per nome.
fn info_fn(info: &Callable, names: &[(String, i64)]) -> impl Fn(&str) -> Value {
    let mut cache: HashMap<String, Value> = HashMap::new();
    for (n, _) in names {
        if cache.contains_key(n) {
            continue;
        }
        let v = if info.is_valid() { info.call(&[n.to_variant()]) } else { Variant::nil() };
        let v = if v.get_type() == VariantType::DICTIONARY { variant_to_json(&v) } else { Value::Object(Default::default()) };
        cache.insert(n.clone(), v);
    }
    move |n: &str| cache.get(n).cloned().unwrap_or(Value::Object(Default::default()))
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct DeckDraftCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl DeckDraftCore {
    #[func]
    fn group_key(card: VarDictionary, kind: GString) -> GString {
        GString::from(core::group_key(&variant_to_json(&card.to_variant()), &kind.to_string()).as_str())
    }

    #[func]
    fn is_land(card: VarDictionary) -> bool {
        core::is_land(&variant_to_json(&card.to_variant()))
    }

    /// `[{key, label, cards: Array[DeckCard]}]` del main, con gli stessi oggetti carta.
    #[func]
    fn groups(main: Variant, by: GString, info: Callable) -> VarArray {
        let (objs, pairs) = cards_of(&main);
        let f = info_fn(&info, &pairs);
        core::groups(&pairs, &by.to_string(), &f)
            .into_iter()
            .map(|g| {
                let cards: Array<Gd<DeckCard>> = g.cards.iter().map(|i| objs[*i].clone()).collect();
                let mut d = VarDictionary::new();
                d.set("key", g.key.as_str());
                d.set("label", g.label.as_str());
                d.set("cards", &cards.to_variant());
                d.to_variant()
            })
            .collect()
    }

    #[func]
    fn curve(main: Variant, info: Callable) -> VarDictionary {
        let (_, pairs) = cards_of(&main);
        json_to_dictionary(&core::curve(&pairs, &info_fn(&info, &pairs)))
    }

    #[func]
    fn type_counts(main: Variant, info: Callable) -> VarDictionary {
        let (_, pairs) = cards_of(&main);
        json_to_dictionary(&core::type_counts(&pairs, &info_fn(&info, &pairs)))
    }
}
