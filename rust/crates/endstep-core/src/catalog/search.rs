//! Ricerca nel catalogo locale: scansione lineare con filtri in AND (spec della tappa 2).

use super::card::{Catalog, CatalogCard};

/// Risultati massimi restituiti per ricerca (`total` conta comunque tutte le carte trovate).
pub const MAX_RESULTS: usize = 200;
/// Caratteri minimi del nome o del testo perché contino come filtro.
const MIN_CHARS: usize = 2;

/// Filtri della ricerca. `kind` vuoto o uno tra creature, instant, sorcery, artifact,
/// enchantment, planeswalker, land, battle; `costs` da 0 a 7 (7 = "7+"); `format` chiave di
/// Scryfall (vedi `scryfall_format`) o vuoto.
#[derive(Default, Clone, Debug)]
pub struct Filters {
    pub name: String,
    pub colors: Vec<String>,
    pub kind: String,
    pub costs: Vec<u8>,
    pub text: String,
    pub format: String,
}

impl Filters {
    /// true se c'è qualcosa da cercare; il formato da solo non basta.
    pub fn is_active(&self) -> bool {
        self.name.trim().chars().count() >= MIN_CHARS
            || !self.colors.is_empty()
            || !self.kind.trim().is_empty()
            || !self.costs.is_empty()
            || self.text.trim().chars().count() >= MIN_CHARS
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct SearchResult {
    pub names: Vec<String>,
    pub total: usize,
}

/// Chiave di Scryfall per un formatId del client; None se Scryfall non lo conosce.
pub fn scryfall_format(format_id: &str) -> Option<&'static str> {
    match format_id {
        "Standard" => Some("standard"),
        "Pioneer" => Some("pioneer"),
        "Modern" => Some("modern"),
        "Legacy" => Some("legacy"),
        "Vintage" => Some("vintage"),
        "Pauper" => Some("pauper"),
        "Commander" => Some("commander"),
        "duel-commander" => Some("duel"),
        _ => None,
    }
}

struct Prepared {
    name: String,
    colors: Vec<char>,
    colorless: bool,
    kind: String,
    costs: Vec<u8>,
    text: String,
    format: String,
}

impl Prepared {
    fn from(f: &Filters) -> Prepared {
        let mut colors = Vec::new();
        let mut colorless = false;
        for c in &f.colors {
            match c.trim().to_ascii_uppercase().as_str() {
                "C" => colorless = true,
                s => colors.extend(s.chars().next()),
            }
        }
        let text = f.text.trim().to_lowercase();
        Prepared {
            name: f.name.trim().to_lowercase(),
            colors,
            colorless,
            kind: f.kind.trim().to_lowercase(),
            costs: f.costs.clone(),
            text: if text.chars().count() >= MIN_CHARS { text } else { String::new() },
            format: f.format.trim().to_string(),
        }
    }

    fn matches(&self, c: &CatalogCard) -> bool {
        if !self.name.is_empty() && !c.names.iter().any(|n| n.contains(&self.name)) {
            return false;
        }
        if (!self.colors.is_empty() || self.colorless)
            && !(self.colors.iter().any(|x| c.colors.contains(*x)) || (self.colorless && c.colors.is_empty()))
        {
            return false;
        }
        if !self.kind.is_empty() && !c.types.iter().any(|t| t.split_whitespace().any(|w| w == self.kind)) {
            return false;
        }
        if !self.costs.is_empty() {
            let v = if c.cmc.is_finite() && c.cmc > 0.0 { c.cmc.floor().min(7.0) as u8 } else { 0 };
            if !self.costs.contains(&v) {
                return false;
            }
        }
        if !self.text.is_empty() && !c.text.contains(&self.text) {
            return false;
        }
        if !self.format.is_empty() && !c.legal.iter().any(|f| *f == self.format) {
            return false;
        }
        true
    }
}

impl Catalog {
    /// Carte che soddisfano tutti i filtri (nome della prima faccia): prima i nomi che iniziano
    /// con il nome cercato, poi gli altri, ciascun gruppo in ordine alfabetico; al massimo
    /// `MAX_RESULTS`. Senza filtri attivi nessun risultato.
    pub fn search(&self, f: &Filters) -> SearchResult {
        if !f.is_active() {
            return SearchResult::default();
        }
        let p = Prepared::from(f);
        let mut found: Vec<(bool, String, &str)> = self
            .cards
            .iter()
            .filter(|c| p.matches(c))
            .map(|c| {
                let low = c.name.to_lowercase();
                (!(p.name.is_empty() || low.starts_with(&p.name)), low, c.name.as_str())
            })
            .collect();
        found.sort();
        let total = found.len();
        SearchResult { names: found.into_iter().take(MAX_RESULTS).map(|(_, _, n)| n.to_string()).collect(), total }
    }
}
