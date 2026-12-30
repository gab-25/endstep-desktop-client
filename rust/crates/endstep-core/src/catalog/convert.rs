//! Conversione a flusso del bulk "Oracle Cards" di Scryfall nel file compatto: un elemento alla
//! volta, senza tenere in memoria il bulk intero. Accetta l'array JSON (`download_uri`) e il JSON
//! Lines, una carta per riga (`jsonl_download_uri`), entrambi anche gzip.

use super::card::{Catalog, CatalogCard, CatalogError, SCRYFALL_FORMATS};
use serde::de::{Deserializer, SeqAccess, Visitor};
use serde::Deserialize;
use std::collections::HashMap;
use std::fmt;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::Path;

/// Layout che non sono carte da mazzo.
const SKIP_LAYOUTS: [&str; 7] = ["token", "double_faced_token", "emblem", "art_series", "planar", "scheme", "vanguard"];
const WUBRG: [char; 5] = ['W', 'U', 'B', 'R', 'G'];

#[derive(Deserialize, Default)]
#[serde(default)]
struct ScryfallFace {
    name: String,
    type_line: String,
    oracle_text: String,
    colors: Vec<String>,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct ScryfallCard {
    name: String,
    layout: String,
    games: Vec<String>,
    type_line: String,
    oracle_text: String,
    cmc: f64,
    colors: Vec<String>,
    legalities: HashMap<String, String>,
    card_faces: Vec<ScryfallFace>,
}

fn to_card(s: ScryfallCard) -> Option<CatalogCard> {
    if SKIP_LAYOUTS.contains(&s.layout.as_str()) || !s.games.iter().any(|g| g == "paper") || s.name.is_empty() {
        return None;
    }
    let front = s.name.split(" // ").next().unwrap_or(&s.name).to_string();
    let mut names = vec![s.name.to_lowercase()];
    let mut types = Vec::new();
    let mut texts = Vec::new();
    let mut colors: Vec<String> = s.colors.clone();
    if s.card_faces.is_empty() {
        types.push(s.type_line.to_lowercase());
        texts.push(s.oracle_text.to_lowercase());
    } else {
        for f in &s.card_faces {
            let n = f.name.to_lowercase();
            if !names.contains(&n) {
                names.push(n);
            }
            types.push(f.type_line.to_lowercase());
            texts.push(f.oracle_text.to_lowercase());
            colors.extend(f.colors.iter().cloned());
        }
    }
    let colors: String = WUBRG.iter().filter(|c| colors.iter().any(|x| x.starts_with(**c))).collect();
    let legal = SCRYFALL_FORMATS
        .iter()
        .filter(|f| matches!(s.legalities.get(**f).map(String::as_str), Some("legal" | "restricted")))
        .map(|f| f.to_string())
        .collect();
    Some(CatalogCard { name: front, names, types, text: texts.join("\n"), cmc: s.cmc, colors, legal })
}

struct CardsVisitor;

impl<'de> Visitor<'de> for CardsVisitor {
    type Value = Vec<CatalogCard>;

    fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str("un array di carte di Scryfall")
    }

    fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Self::Value, A::Error> {
        let mut out = Vec::new();
        while let Some(card) = seq.next_element::<ScryfallCard>()? {
            if let Some(c) = to_card(card) {
                out.push(c);
            }
        }
        Ok(out)
    }
}

/// Primo byte non di spazio (senza consumarlo).
fn first_byte(r: &mut impl BufRead) -> Result<Option<u8>, CatalogError> {
    loop {
        let buf = r.fill_buf().map_err(|_| CatalogError::Io)?;
        if buf.is_empty() {
            return Ok(None);
        }
        match buf.iter().position(|b| !b.is_ascii_whitespace()) {
            Some(i) => return Ok(Some(buf[i])),
            None => {
                let n = buf.len();
                r.consume(n);
            }
        }
    }
}

fn read_cards(mut reader: impl BufRead) -> Result<Vec<CatalogCard>, CatalogError> {
    match first_byte(&mut reader)? {
        Some(b'[') => {
            let mut de = serde_json::Deserializer::from_reader(reader);
            let cards = de.deserialize_seq(CardsVisitor).map_err(|_| CatalogError::Format)?;
            de.end().map_err(|_| CatalogError::Format)?;
            Ok(cards)
        }
        Some(b'{') => {
            let mut out = Vec::new();
            for card in serde_json::Deserializer::from_reader(reader).into_iter::<ScryfallCard>() {
                if let Some(c) = to_card(card.map_err(|_| CatalogError::Format)?) {
                    out.push(c);
                }
            }
            Ok(out)
        }
        _ => Err(CatalogError::Format),
    }
}

/// Converte `src` (JSON o gzip) in `dest`; restituisce le carte tenute. Su errore (anche nessuna
/// carta tenuta) `dest` non viene toccato.
pub fn convert_bulk(src: &Path, dest: &Path) -> Result<usize, CatalogError> {
    let f = File::open(src).map_err(|_| CatalogError::Io)?;
    let mut r = BufReader::with_capacity(1 << 16, f);
    let gz = r.fill_buf().map_err(|_| CatalogError::Io)?.starts_with(&[0x1f, 0x8b]);
    let cards = if gz {
        read_cards(BufReader::new(flate2::read::GzDecoder::new(r)))?
    } else {
        read_cards(r)?
    };
    let n = cards.len();
    // Un bulk senza carte (array vuoto, oggetto d'errore) non è un catalogo: il vecchio resta.
    if n == 0 {
        return Err(CatalogError::Format);
    }
    Catalog { cards }.save(dest)?;
    Ok(n)
}
