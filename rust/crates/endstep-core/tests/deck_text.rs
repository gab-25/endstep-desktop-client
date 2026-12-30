use endstep_core::decks::deck_text::{Parsed, export, link_source, parse};
use endstep_core::protocol::models::{Deck, DeckCard};

fn names(list: &[DeckCard]) -> Vec<&str> {
    list.iter().map(|c| c.name.as_str()).collect()
}

fn counts(list: &[DeckCard]) -> Vec<i64> {
    list.iter().map(|c| c.count).collect()
}

fn card(name: &str, count: i64, printing: &str) -> DeckCard {
    let mut c = DeckCard { name: name.into(), count, ..Default::default() };
    c.set_printing(printing);
    c
}

fn deck() -> Deck {
    Deck { name: "Burn".into(), main: vec![card("Lightning Bolt", 4, "2x2:117"), card("Mountain", 20, "")],
        sideboard: vec![card("Duress", 2, "m19:94")], ..Default::default() }
}

fn errors(p: &Parsed) -> Vec<(i64, &str)> {
    p.errors.iter().map(|(l, t)| (*l, t.as_str())).collect()
}

#[test]
fn parse_plain() {
    let r = parse("4 Lightning Bolt\n4x Counterspell\n2X Island\nForest\n# a comment\n// Creatures\n");
    assert_eq!(names(&r.main), vec!["Lightning Bolt", "Counterspell", "Island", "Forest"]);
    assert_eq!(counts(&r.main), vec![4, 4, 2, 1]);
    assert!(r.sideboard.is_empty() && r.commanders.is_empty() && r.companion.is_empty() && r.errors.is_empty());
}

#[test]
fn parse_mtga_with_set() {
    let r = parse("Deck\n4 Lightning Bolt (2X2) 117\n2 Fire // Ice (MH2) 290\n20 Mountain\n\nSideboard\n2 Duress (M19) 94\n");
    assert_eq!(names(&r.main), vec!["Lightning Bolt", "Fire", "Mountain"]);
    assert_eq!(r.main[0].printing(), "2x2:117");
    assert_eq!(r.main[1].printing(), "mh2:290");
    assert_eq!(r.main[2].printing(), "");
    assert_eq!(names(&r.sideboard), vec!["Duress"]);
    assert_eq!(r.sideboard[0].printing(), "m19:94");
    assert!(r.errors.is_empty());
}

#[test]
fn parse_mtgo_blank_line_sideboard() {
    let r = parse("4 Lightning Bolt\n20 Mountain\n\n3 Duress\n1 Smash to Smithereens\n");
    assert_eq!(names(&r.main), vec!["Lightning Bolt", "Mountain"]);
    assert_eq!(names(&r.sideboard), vec!["Duress", "Smash to Smithereens"]);
    assert_eq!(counts(&r.sideboard), vec![3, 1]);
    let c = parse("99 Forest\n\n1 Azusa, Lost but Seeking\n");
    assert_eq!(c.commanders, vec!["Azusa, Lost but Seeking"]);
    assert!(c.sideboard.is_empty());
    assert_eq!(counts(&c.main), vec![99]);
    let full = parse("4 Lightning Bolt\n36 Goblin Guide\n20 Mountain\n\n4 Duress\n11 Smash to Smithereens\n");
    assert_eq!(names(&full.sideboard), vec!["Duress", "Smash to Smithereens"]);
    let split = parse("20 Goblin Guide\n\n24 Mountain\n");
    assert_eq!(counts(&split.main), vec![20, 24]);
    assert!(split.sideboard.is_empty());
    let big = parse("40 Mountain\n\n16 Duress\n");
    assert!(big.sideboard.is_empty());
    assert_eq!(counts(&big.main), vec![40, 16]);
    let g = parse("4 Lightning Bolt\n\n4 Duress\n\n20 Mountain\n");
    assert_eq!(names(&g.main), vec!["Lightning Bolt", "Duress", "Mountain"]);
}

#[test]
fn parse_sections_commander_companion() {
    let r = parse("About\nName My Deck\n\nCommander\n1 Atraxa, Praetors’ Voice\n\nCompanion\n1 Lurrus of the Dream-Den\n\nDeck\n98 Forest\n\nSideboard:\n1 Island\n");
    assert_eq!(r.name, "My Deck");
    assert_eq!(r.commanders, vec!["Atraxa, Praetors' Voice"]);
    assert_eq!(r.companion, "Lurrus of the Dream-Den");
    assert_eq!(names(&r.main), vec!["Forest"]);
    assert_eq!(names(&r.sideboard), vec!["Lurrus of the Dream-Den", "Island"]);
    assert!(r.errors.is_empty());
}

#[test]
fn parse_merges_duplicates() {
    let r = parse("2 Lightning Bolt\n2x Lightning Bolt (2X2) 117\nLightning Bolt\n1 Jace, the Mind Sculptor\n1 Jace,the Mind Sculptor\n");
    assert_eq!(names(&r.main), vec!["Lightning Bolt", "Jace, the Mind Sculptor"]);
    assert_eq!(counts(&r.main), vec![5, 2]);
    assert_eq!(r.main[0].printing(), "2x2:117");
}

#[test]
fn parse_bad_lines_reported() {
    let r = parse("4 Lightning Bolt\n4\nxx Forest\n4 \n0 Island\nx\n20 Mountain\n");
    assert_eq!(names(&r.main), vec!["Lightning Bolt", "Mountain"]);
    assert_eq!(errors(&r), vec![(2, "4"), (3, "xx Forest"), (4, "4 "), (5, "0 Island"), (6, "x")]);
}

#[test]
fn parse_other_site_headers_and_foil_marks() {
    let r = parse("Creatures (4)\n4 Goblin Guide *F*\nLands (20):\n20 Mountain\nSIDEBOARD:\nSB: 2 Duress\n");
    assert_eq!(names(&r.main), vec!["Goblin Guide", "Mountain"]);
    assert_eq!(names(&r.sideboard), vec!["Duress"]);
    assert!(r.errors.is_empty());
}

#[test]
fn parse_mtgo_dek_and_forge_dck() {
    let r = parse("<?xml version=\"1.0\"?>\n<Deck>\n<Cards CatID=\"1\" Quantity=\"4\" Sideboard=\"false\" Name=\"Lightning Bolt\" />\n<Cards CatID=\"2\" Quantity=\"2\" Sideboard=\"true\" Name=\"Duress\" />\n<Cards Quantity=\"oops\" />\n</Deck>");
    assert_eq!(names(&r.main), vec!["Lightning Bolt"]);
    assert_eq!(names(&r.sideboard), vec!["Duress"]);
    assert_eq!(errors(&r), vec![(5, "<Cards Quantity=\"oops\" />")]);
    let d = parse("[metadata]\nName=Burn\n[Main]\n4 Lightning Bolt|2X2|1\nbad line\n[Sideboard]\n2 Duress\n");
    assert_eq!(d.name, "Burn");
    assert_eq!(names(&d.main), vec!["Lightning Bolt"]);
    assert_eq!(names(&d.sideboard), vec!["Duress"]);
    assert_eq!(errors(&d), vec![(5, "bad line")]);
}

#[test]
fn export_text_roundtrip() {
    let text = export(&deck(), "text");
    assert_eq!(text, "4 Lightning Bolt (2X2) 117\n20 Mountain\n\nSideboard\n2 Duress (M19) 94");
    let r = parse(&text);
    assert_eq!(r.main[0].printing(), "2x2:117");
    let c = Deck { commanders: vec!["Azusa, Lost but Seeking".into()], main: vec![card("Forest", 99, "")], ..Default::default() };
    assert_eq!(export(&c, "text"), "Commander\n1 Azusa, Lost but Seeking\n\nDeck\n99 Forest");
    assert_eq!(export(&Deck::default(), "text"), "");
}

#[test]
fn export_mtgo_and_mtga() {
    let mut d = deck();
    d.commanders = vec!["Azusa, Lost but Seeking".into()];
    assert_eq!(export(&d, "mtgo"), "4 Lightning Bolt\n20 Mountain\n\n2 Duress\n1 Azusa, Lost but Seeking");
    let mut plain = deck();
    plain.sideboard.clear();
    assert_eq!(export(&plain, "mtgo"), "4 Lightning Bolt\n20 Mountain");
    assert_eq!(export(&deck(), "mtga"), "Deck\n4 Lightning Bolt (2X2) 117\n20 Mountain\n\nSideboard\n2 Duress (M19) 94");
    let side_only = Deck { sideboard: vec![card("Duress", 1, "")], ..Default::default() };
    assert_eq!(export(&side_only, "mtga"), "Deck\n\nSideboard\n1 Duress");
    assert_eq!(export(&deck(), "boh"), export(&deck(), "text"));
}

#[test]
fn export_mtga_companion_roundtrip() {
    let d = Deck {
        commanders: vec!["Jegantha, the Wellspring".into()],
        companion: "Lurrus of the Dream-Den".into(),
        main: vec![card("Lightning Bolt", 1, "2x2:117"), card("Mountain", 97, "")],
        sideboard: vec![card("Lurrus of the Dream-Den", 1, "iko:226"), card("Duress", 1, "")],
        ..Default::default()
    };
    let text = export(&d, "mtga");
    assert_eq!(text, "Commander\n1 Jegantha, the Wellspring\n\nCompanion\n1 Lurrus of the Dream-Den (IKO) 226\n\nDeck\n1 Lightning Bolt (2X2) 117\n97 Mountain\n\nSideboard\n1 Lurrus of the Dream-Den (IKO) 226\n1 Duress");
    let r = parse(&text);
    assert_eq!(r.commanders, d.commanders);
    assert_eq!(r.companion, d.companion);
    assert_eq!(counts(&r.sideboard), vec![1, 1]);
    let back = Deck { commanders: r.commanders.clone(), companion: r.companion.clone(), main: r.main.clone(), sideboard: r.sideboard.clone(), ..Default::default() };
    assert_eq!(export(&back, "mtga"), text);
    assert!(!export(&d, "text").contains("Companion"));
}

#[test]
fn parse_bom_crlf_nbsp() {
    let r = parse("\u{FEFF}Deck\r\n4\u{00A0}Lightning Bolt\r\n20 Mountain\r\n\r\nSideboard\r\n2 Duress\r\n");
    assert_eq!(names(&r.main), vec!["Lightning Bolt", "Mountain"]);
    assert_eq!(counts(&r.main), vec![4, 20]);
    assert_eq!(names(&r.sideboard), vec!["Duress"]);
    assert!(r.errors.is_empty());
    let dek = parse("\u{FEFF}<?xml version=\"1.0\"?>\r\n<Deck>\r\n<Cards CatID=\"1\" Quantity=\"4\" Sideboard=\"false\" Name=\"Lightning Bolt\" />\r\n</Deck>");
    assert_eq!(counts(&dek.main), vec![4]);
}

#[test]
fn norm_typography_and_commas() {
    let r = parse("1 Jace,the  Mind—Sculptor\n1 “Ach! Hans, Run!”\n1 Borrowing 100,000 Arrows\n");
    assert_eq!(names(&r.main), vec!["Jace, the Mind-Sculptor", "\"Ach! Hans, Run!\"", "Borrowing 100,000 Arrows"]);
}

#[test]
fn link_sources() {
    assert_eq!(link_source("https://moxfield.com/decks/abc"), "moxfield");
    assert_eq!(link_source("https://www.moxfield.com/decks/abc"), "moxfield");
    assert_eq!(link_source("archidekt.com/decks/123/x"), "archidekt");
    assert_eq!(link_source("https://www.mtggoldfish.com/deck/1"), "mtggoldfish");
    assert_eq!(link_source("http://tappedout.net/mtg-decks/x/"), "tappedout");
    assert_eq!(link_source("https://www.mtgtop8.com/event?e=1&d=2"), "mtgtop8");
    assert_eq!(link_source("https://deckstats.net/decks/1/2"), "deckstats");
    assert_eq!(link_source("https://notmoxfield.com/decks/abc"), "");
    assert_eq!(link_source("https://moxfield.com.evil.example/decks"), "");
    assert_eq!(link_source("ftp://moxfield.com/decks/abc"), "");
    assert_eq!(link_source("https://user@moxfield.com:443/x"), "moxfield");
    assert_eq!(link_source(""), "");
}

#[test]
fn huge_counts_do_not_overflow() {
    let big = i64::MAX.to_string();
    let r = parse(&format!("{big} Island\n{big} Island\n"));
    assert_eq!(r.main[0].count, i64::MAX);
}
