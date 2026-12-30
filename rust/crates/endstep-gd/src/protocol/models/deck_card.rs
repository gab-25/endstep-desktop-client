use super::gstr;
use crate::convert::{dictionary_to_json, json_to_dictionary, json_to_variant};
use endstep_core::protocol::models as core;
use godot::prelude::*;

/// Carta di un deck (sostituisce `deck_card.gd`). `printing` è `"<set>:<numero>"` calcolata da
/// `set_code` e `collector_number`; assegnarla li aggiorna.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct DeckCard {
    #[var]
    pub name: GString,
    #[var]
    #[init(val = 1)]
    pub count: i64,
    #[var]
    pub set_code: GString,
    #[var]
    pub collector_number: GString,
    #[allow(dead_code)]
    #[var(get = get_printing, set = set_printing)]
    printing: GString,
    #[var]
    pub raw: VarDictionary,
}

impl DeckCard {
    pub fn from_core(c: &core::DeckCard, raw: VarDictionary) -> Gd<DeckCard> {
        Gd::from_init_fn(|_| DeckCard {
            name: gstr(&c.name),
            count: c.count,
            set_code: gstr(&c.set_code),
            collector_number: gstr(&c.collector_number),
            printing: GString::new(),
            raw,
        })
    }

    pub fn to_core(&self) -> core::DeckCard {
        core::DeckCard {
            name: self.name.to_string(),
            count: self.count,
            set_code: self.set_code.to_string(),
            collector_number: self.collector_number.to_string(),
            raw: dictionary_to_json(&self.raw),
        }
    }

    pub fn list_from_core(list: &[core::DeckCard]) -> Array<Gd<DeckCard>> {
        list.iter().map(|c| DeckCard::from_core(c, json_to_dictionary(&c.raw))).collect()
    }

    pub fn list_to_core(list: &Array<Gd<DeckCard>>) -> Vec<core::DeckCard> {
        list.iter_shared().map(|c| c.bind().to_core()).collect()
    }
}

#[godot_api]
impl DeckCard {
    #[func]
    fn get_printing(&self) -> GString {
        gstr(&self.to_core().printing())
    }

    #[func]
    fn set_printing(&mut self, value: GString) {
        let mut c = self.to_core();
        c.set_printing(&value.to_string());
        self.set_code = gstr(&c.set_code);
        self.collector_number = gstr(&c.collector_number);
    }

    #[func]
    fn from_dict(d: VarDictionary) -> Gd<DeckCard> {
        let core = core::DeckCard::from_value(&dictionary_to_json(&d));
        DeckCard::from_core(&core, d)
    }

    /// Elenco da un array del server; voci non dizionario o senza nome scartate.
    #[func]
    fn list_from(v: Variant) -> Array<Gd<DeckCard>> {
        let mut out = Array::new();
        if let Ok(arr) = v.try_to::<VarArray>() {
            for e in arr.iter_shared() {
                if let Ok(d) = e.try_to::<VarDictionary>() {
                    let c = DeckCard::from_dict(d);
                    if !c.bind().name.is_empty() {
                        out.push(&c);
                    }
                }
            }
        }
        out
    }

    /// Forma del server per `POST`/`PUT`: la stampa solo se scelta.
    #[func]
    fn to_dict(&self) -> VarDictionary {
        json_to_variant(&self.to_core().to_value()).to()
    }
}
