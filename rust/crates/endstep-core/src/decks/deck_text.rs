//! Testo di import ed export dei deck, come `deck_text.gd` (`deckFormats` e `deckExport` del
//! sito), con una differenza voluta: nessuna riga sparisce in silenzio. Le righe che il sito
//! scarterebbe o leggerebbe male finiscono in `errors` con il loro numero.
//!
//! Lettura: XML `.dek` di MTGO, Forge `.dck`, altrimenti testo (righe `4 Name`, `4x Name`,
//! `Name`, MTGA `4 Name (SET) 123`; intestazioni di sezione; sideboard MTGO dopo una riga vuota;
//! comandanti da un blocco di 1–2 carte che porta il totale a 100; commenti, `*F*`, `A // B`,
//! segni tipografici, nomi doppi sommati, BOM e spazi non separabili).
//!
//! I pattern usano classi ASCII (`[0-9]`, `(?-u:\s)`) come le RegEx di Godot (PCRE2 senza UCP).

use crate::protocol::models::{Deck, DeckCard};
use regex::Regex;
use std::sync::LazyLock;

pub const NOTHING_READ: &str = "Nothing here reads as a card list: one card per line, like “4 Lightning Bolt”.";
pub const KINDS: [&str; 3] = ["text", "mtga", "mtgo"];
pub const MTGO_SIDEBOARD_MAX: i64 = 15;
pub const LINK_SOURCES: [(&str, &str); 6] = [
    ("moxfield.com", "moxfield"),
    ("archidekt.com", "archidekt"),
    ("mtggoldfish.com", "mtggoldfish"),
    ("tappedout.net", "tappedout"),
    ("mtgtop8.com", "mtgtop8"),
    ("deckstats.net", "deckstats"),
];

macro_rules! rx {
    ($name:ident, $p:expr) => {
        static $name: LazyLock<Regex> = LazyLock::new(|| Regex::new($p).unwrap());
    };
}

rx!(P_COUNT, r"^([0-9]+)[xX]?(?-u:\s)+(.+?)(?:(?-u:\s)+\(([A-Za-z0-9]+)\)(?:(?-u:\s)+([^\t\n\x0B\x0C\r ()]+))?)?$");
rx!(P_BAD_COUNT, r"^[0-9xX]+(?:(?-u:\s)|$)");
rx!(P_FOIL, r"(?:(?-u:\s)+\*[A-Za-z]{1,2}\*)+(?-u:\s)*$");
rx!(P_MAIN, r"(?i)^(Deck|Mainboard|Main Deck|Main)(?:(?-u:\s)*\([0-9]+\))?:?$");
rx!(P_SIDE, r"(?i)^(Sideboard|SB|Side)(?:(?-u:\s)*\([0-9]+\))?:?$");
rx!(P_COMMANDER, r"(?i)^Commanders?(?:(?-u:\s)*\([0-9]+\))?:?$");
rx!(P_COMPANION, r"(?i)^Companion(?:(?-u:\s)*\([0-9]+\))?:?$");
rx!(P_SB_PREFIX, r"(?i)^SB:(?-u:\s)*(.+)$");
rx!(P_SB_COMMENT, r"(?i)^(//|#)(?-u:\s)*sideboard$");
rx!(P_GROUP, r"(?i)^(Creatures?|Planeswalkers?|Instants?|Sorcery|Sorceries|Artifacts?|Enchantments?|Battles?|Lands?|Spells?|Other)(?:(?-u:\s)*\([0-9]+\))?:?$");
rx!(P_DEK, r#"Cards(?-u:\s)+CatID="[^"]*"(?-u:\s)+Quantity="([0-9]+)"(?-u:\s)+Sideboard="(true|false)"(?-u:\s)+Name="([^"]+)""#);
rx!(P_DCK, r"^([0-9]+)(?-u:\s)+(.+)$");
rx!(P_ABOUT_NAME, r"(?i)^Name(?-u:\s)+(.+)$");
rx!(P_WS, r"(?-u:\s)+");

/// Come `String.strip_edges()` di Godot: toglie i caratteri di codice ≤ 32 ai due capi.
pub fn strip(s: &str) -> &str {
    s.trim_matches(|c: char| (c as u32) <= 32)
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Parsed {
    pub main: Vec<DeckCard>,
    pub sideboard: Vec<DeckCard>,
    pub commanders: Vec<String>,
    pub companion: String,
    pub name: String,
    /// `(riga da 1, testo com'era)`.
    pub errors: Vec<(i64, String)>,
}

#[derive(Default)]
struct St {
    main: Vec<DeckCard>,
    sideboard: Vec<DeckCard>,
    commanders: Vec<DeckCard>,
    companion: String,
    companion_card: Option<DeckCard>,
    name: String,
    errors: Vec<(i64, String)>,
    saw_commander: bool,
}

pub fn parse(text: &str) -> Parsed {
    let mut st = St::default();
    let src = text.strip_prefix('\u{FEFF}').unwrap_or(text).replace('\u{00A0}', " ");
    let t = strip(&src);
    if t.starts_with("<?xml") || t.starts_with("<Deck") {
        parse_dek(&src, &mut st);
    } else if t.contains("[Main]") || t.contains("[metadata]") {
        parse_dck(&src, &mut st);
    } else {
        parse_text(&src, &mut st);
    }
    if let Some(comp) = st.companion_card.take()
        && !st.sideboard.iter().any(|c| c.name == comp.name)
    {
        st.sideboard.insert(0, comp);
    }
    fold_commanders(&mut st);
    Parsed {
        main: st.main,
        sideboard: st.sideboard,
        commanders: st.commanders.into_iter().map(|c| c.name).collect(),
        companion: st.companion,
        name: st.name,
        errors: st.errors,
    }
}

fn lines(text: &str) -> Vec<&str> {
    text.split('\n').map(|l| l.strip_suffix('\r').unwrap_or(l)).collect()
}

fn add(list: &mut Vec<DeckCard>, card: &DeckCard) {
    if let Some(c) = list.iter_mut().find(|c| c.name == card.name) {
        c.count = c.count.saturating_add(card.count);
        if c.printing().is_empty() && !card.printing().is_empty() {
            c.set_printing(&card.printing());
        }
        return;
    }
    let mut copy = DeckCard { name: card.name.clone(), count: card.count, ..Default::default() };
    copy.set_printing(&card.printing());
    list.push(copy);
}

fn total(list: &[DeckCard]) -> i64 {
    list.iter().fold(0i64, |n, c| n.saturating_add(c.count))
}

fn commander_block(b: &[DeckCard]) -> bool {
    (1..=2).contains(&b.len()) && b.iter().all(|c| c.count == 1)
}

fn flush(blocks: &[Vec<DeckCard>], st: &mut St) {
    for b in blocks {
        for c in b {
            add(&mut st.main, c);
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Section {
    Main,
    Sideboard,
    Commander,
    Companion,
}

fn parse_text(text: &str, st: &mut St) {
    let mut section = Section::Main;
    let mut about = false;
    let mut header_seen = false;
    let mut blocks: Vec<Vec<DeckCard>> = vec![Vec::new()];
    for (i, raw) in lines(text).into_iter().enumerate() {
        let mut e = strip(raw).to_string();
        if e.to_lowercase() == "about" {
            about = true;
            continue;
        }
        if about {
            if let Some(m) = P_ABOUT_NAME.captures(&e) {
                st.name = strip(&m[1]).to_string();
                continue;
            }
            if e.is_empty() {
                continue;
            }
            about = false;
        }
        let header = if P_MAIN.is_match(&e) {
            Some(Section::Main)
        } else if P_SIDE.is_match(&e) {
            Some(Section::Sideboard)
        } else if P_COMMANDER.is_match(&e) {
            st.saw_commander = true;
            Some(Section::Commander)
        } else if P_COMPANION.is_match(&e) {
            Some(Section::Companion)
        } else if P_SB_COMMENT.is_match(&e) {
            Some(Section::Sideboard)
        } else {
            None
        };
        if let Some(h) = header {
            if !header_seen {
                flush(&blocks, st);
                blocks = vec![Vec::new()];
                header_seen = true;
            }
            section = h;
            continue;
        }
        if e.is_empty() {
            if section == Section::Main && !header_seen && !blocks.last().is_none_or(Vec::is_empty) {
                blocks.push(Vec::new());
            }
            continue;
        }
        if e.starts_with("//") || e.starts_with('#') || P_GROUP.is_match(&e) {
            continue;
        }
        let mut to_side = false;
        if let Some(m) = P_SB_PREFIX.captures(&e) {
            to_side = true;
            e = strip(&m[1]).to_string();
        }
        let Some(card) = read_line(&P_FOIL.replace(&e, "")) else {
            st.errors.push((i as i64 + 1, raw.to_string()));
            continue;
        };
        if to_side {
            add(&mut st.sideboard, &card);
        } else if section == Section::Main && !header_seen {
            add(blocks.last_mut().expect("blocco"), &card);
        } else {
            match section {
                Section::Main => add(&mut st.main, &card),
                Section::Sideboard => add(&mut st.sideboard, &card),
                Section::Commander => add(&mut st.commanders, &card),
                Section::Companion if st.companion.is_empty() => {
                    st.companion = card.name.clone();
                    st.companion_card = Some(card);
                }
                Section::Companion => add(&mut st.sideboard, &card),
            }
        }
    }
    if header_seen {
        return;
    }
    let filled: Vec<Vec<DeckCard>> = blocks.into_iter().filter(|b| !b.is_empty()).collect();
    if filled.len() == 2 {
        let (a, b) = (&filled[0], &filled[1]);
        let sum = total(a) + total(b);
        if commander_block(b) && sum == 100 {
            flush(std::slice::from_ref(a), st);
            st.commanders = b.clone();
            st.saw_commander = true;
        } else if commander_block(a) && sum == 100 {
            flush(std::slice::from_ref(b), st);
            st.commanders = a.clone();
            st.saw_commander = true;
        } else if total(b) <= MTGO_SIDEBOARD_MAX && total(b) < total(a) {
            flush(std::slice::from_ref(a), st);
            for c in b {
                add(&mut st.sideboard, c);
            }
        } else {
            flush(&filled, st);
        }
    } else {
        flush(&filled, st);
    }
}

/// Carta di una riga; `None` se la riga non si legge (quantità mancante, malformata o 0, nome di
/// un solo carattere).
fn read_line(e: &str) -> Option<DeckCard> {
    let mut c = DeckCard::default();
    if let Some(m) = P_COUNT.captures(e) {
        c.count = m[1].parse().unwrap_or(0);
        c.name = norm(&m[2]);
        let set = m.get(3).map(|x| x.as_str()).unwrap_or("");
        let number = m.get(4).map(|x| x.as_str()).unwrap_or("");
        if !set.is_empty() && !number.is_empty() {
            c.set_printing(&format!("{}:{number}", set.to_lowercase()));
        }
        if c.count <= 0 {
            return None;
        }
    } else {
        if P_BAD_COUNT.is_match(e) || e.chars().count() <= 1 {
            return None;
        }
        c.name = norm(e);
    }
    (c.name.chars().count() > 1).then_some(c)
}

/// Il sito: senza sezione Commander, 1–2 voci nel sideboard che col main fanno 100 sono i
/// comandanti. Non con un compagno dichiarato.
fn fold_commanders(st: &mut St) {
    if st.saw_commander || !st.commanders.is_empty() || st.sideboard.is_empty() || !st.companion.is_empty() {
        return;
    }
    let r = st.sideboard.len();
    if (1..=2).contains(&r) && total(&st.main) + r as i64 == 100 {
        let mut cmd = std::mem::take(&mut st.sideboard);
        for c in &mut cmd {
            c.count = 1;
        }
        st.commanders = cmd;
        st.saw_commander = true;
    }
}

/// Prima faccia di "A // B" e segni tipografici normalizzati.
pub fn norm(card_name: &str) -> String {
    let s = card_name.find(" // ").map(|i| &card_name[..i]).unwrap_or(card_name);
    let s: String = strip(s)
        .chars()
        .map(|ch| match ch {
            '‘' | '’' | 'ʼ' | '′' => '\'',
            '“' | '”' => '"',
            '‐' | '‑' | '‒' | '–' | '—' | '−' => '-',
            '꞉' | '：' => ':',
            other => other,
        })
        .collect();
    let s = P_WS.replace_all(&s, " ");
    strip(&commas(&s)).to_string()
}

/// `" ?,(?![0-9]) ?"` → `", "` (una virgola non seguita da una cifra, con al più uno spazio
/// prima e uno dopo).
fn commas(s: &str) -> String {
    let chars: Vec<char> = s.chars().collect();
    let mut out = String::with_capacity(s.len() + 4);
    let mut i = 0;
    while i < chars.len() {
        let ch = chars[i];
        if ch == ',' && !chars.get(i + 1).is_some_and(char::is_ascii_digit) {
            if out.ends_with(' ') {
                out.pop();
            }
            out.push_str(", ");
            i += 1;
            if chars.get(i) == Some(&' ') {
                i += 1;
            }
            continue;
        }
        out.push(ch);
        i += 1;
    }
    out
}

fn parse_dek(text: &str, st: &mut St) {
    for (i, line) in lines(text).into_iter().enumerate() {
        if !line.contains("<Cards") {
            continue;
        }
        let m = P_DEK.captures(line);
        let card = m.as_ref().map(|m| DeckCard { count: m[1].parse().unwrap_or(0), name: norm(&m[3]), ..Default::default() });
        match (m, card) {
            (Some(m), Some(c)) if c.count > 0 && !c.name.is_empty() => {
                if &m[2] == "true" {
                    add(&mut st.sideboard, &c);
                } else {
                    add(&mut st.main, &c);
                }
            }
            _ => st.errors.push((i as i64 + 1, line.to_string())),
        }
    }
}

fn parse_dck(text: &str, st: &mut St) {
    #[derive(PartialEq)]
    enum S {
        Meta,
        Main,
        Side,
        Cmd,
    }
    let mut section = S::Meta;
    for (i, raw) in lines(text).into_iter().enumerate() {
        let e = strip(raw);
        match e {
            "[Main]" => {
                section = S::Main;
                continue;
            }
            "[Sideboard]" | "[Companion]" => {
                section = S::Side;
                continue;
            }
            "[Commander]" => {
                section = S::Cmd;
                st.saw_commander = true;
                continue;
            }
            _ => {}
        }
        if let Some(n) = e.strip_prefix("Name=") {
            st.name = strip(n).to_string();
            continue;
        }
        if e.starts_with('[') {
            section = S::Meta;
            continue;
        }
        if e.is_empty() || section == S::Meta {
            continue;
        }
        let card = P_DCK.captures(e).map(|m| DeckCard {
            count: m[1].parse().unwrap_or(0),
            // "4 Lightning Bolt|2X2|1": il set di Forge non è quello del sito, resta il nome.
            name: norm(m[2].split('|').next().unwrap_or("")),
            ..Default::default()
        });
        let Some(c) = card.filter(|c| c.count > 0 && !c.name.is_empty()) else {
            st.errors.push((i as i64 + 1, raw.to_string()));
            continue;
        };
        match section {
            S::Side => add(&mut st.sideboard, &c),
            S::Cmd => add(&mut st.commanders, &c),
            _ => add(&mut st.main, &c),
        }
    }
}

/// Testo del deck nel formato `kind` ("text", "mtga", "mtgo"), uguale a `deckExport` del sito
/// (`mtga` aggiunge la sezione `Companion`). Deck senza carte: "". `kind` sconosciuto: "text".
pub fn export(deck: &Deck, kind: &str) -> String {
    let cmd: Vec<DeckCard> =
        deck.commanders.iter().map(|n| DeckCard { name: n.clone(), count: 1, ..Default::default() }).collect();
    if cmd.is_empty() && deck.main.is_empty() && deck.sideboard.is_empty() {
        return String::new();
    }
    match kind {
        "mtgo" => export_mtgo(deck, &cmd),
        "mtga" => export_sections(deck, &cmd, true, companion_card(deck)),
        _ => export_sections(deck, &cmd, false, None),
    }
}

fn companion_card(deck: &Deck) -> Option<DeckCard> {
    if deck.companion.is_empty() {
        return None;
    }
    let mut c = DeckCard { name: deck.companion.clone(), ..Default::default() };
    if let Some(s) = deck.sideboard.iter().find(|s| s.name == deck.companion) {
        c.set_printing(&s.printing());
    }
    Some(c)
}

fn line(c: &DeckCard, with_printing: bool) -> String {
    let mut s = format!("{} {}", c.count, c.name);
    if with_printing && !c.set_code.is_empty() && !c.collector_number.is_empty() {
        s.push_str(&format!(" ({}) {}", c.set_code.to_uppercase(), c.collector_number));
    }
    s
}

fn lines_of(list: &[DeckCard], with_printing: bool) -> Vec<String> {
    list.iter().map(|c| line(c, with_printing)).collect()
}

fn export_sections(deck: &Deck, cmd: &[DeckCard], deck_header: bool, companion: Option<DeckCard>) -> String {
    let mut blocks = Vec::new();
    if !cmd.is_empty() {
        blocks.push(std::iter::once("Commander".to_string()).chain(lines_of(cmd, true)).collect::<Vec<_>>().join("\n"));
    }
    if let Some(c) = companion {
        blocks.push(format!("Companion\n{}", line(&c, true)));
    }
    let header = deck_header || !cmd.is_empty();
    if !deck.main.is_empty() || header {
        let mut l = if header { vec!["Deck".to_string()] } else { Vec::new() };
        l.extend(lines_of(&deck.main, true));
        blocks.push(l.join("\n"));
    }
    if !deck.sideboard.is_empty() {
        blocks.push(std::iter::once("Sideboard".to_string()).chain(lines_of(&deck.sideboard, true)).collect::<Vec<_>>().join("\n"));
    }
    blocks.join("\n\n")
}

fn export_mtgo(deck: &Deck, cmd: &[DeckCard]) -> String {
    let mut blocks = Vec::new();
    if !deck.main.is_empty() {
        blocks.push(lines_of(&deck.main, false).join("\n"));
    }
    let side: Vec<DeckCard> = deck.sideboard.iter().chain(cmd.iter()).cloned().collect();
    if !side.is_empty() {
        blocks.push(lines_of(&side, false).join("\n"));
    }
    blocks.join("\n\n")
}

/// Sorgente di un link di deck, "" se il dominio non è uno di quelli noti. Solo http/https o
/// senza schema.
pub fn link_source(url: &str) -> String {
    let mut u = strip(url).to_lowercase();
    if let Some(i) = u.find("://") {
        if !matches!(&u[..i], "http" | "https") {
            return String::new();
        }
        u = u[i + 3..].to_string();
    }
    if let Some(j) = u.find(['/', '?', '#']) {
        u.truncate(j);
    }
    if let Some(at) = u.rfind('@') {
        u = u[at + 1..].to_string();
    }
    let host = u.split(':').next().unwrap_or("");
    let host = host.strip_suffix('.').unwrap_or(host).to_string();
    LINK_SOURCES
        .iter()
        .find(|(domain, _)| host == *domain || host.ends_with(&format!(".{domain}")))
        .map(|(_, s)| s.to_string())
        .unwrap_or_default()
}
