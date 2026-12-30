mod support;

use endstep_core::catalog::{Catalog, CatalogCard, Filters, MAX_RESULTS, convert_bulk, scryfall_format};
use std::sync::OnceLock;
use support::{fixture_path, tmp_dir};

/// Catalogo della fixture, convertito una volta (i test girano in parallelo sulla stessa cartella).
fn cat() -> Catalog {
    static C: OnceLock<Catalog> = OnceLock::new();
    C.get_or_init(|| {
        let d = tmp_dir("cat-search");
        let dest = d.join("cards.json.gz");
        convert_bulk(&fixture_path("scryfall/oracle_cards_sample.json"), &dest).unwrap();
        Catalog::load(&dest).unwrap()
    })
    .clone()
}

fn s(v: &[&str]) -> Vec<String> {
    v.iter().map(|x| x.to_string()).collect()
}

fn names(c: &Catalog, f: Filters) -> Vec<String> {
    c.search(&f).names
}

#[test]
fn niente_filtri() {
    let c = cat();
    let r = c.search(&Filters::default());
    assert!(r.names.is_empty());
    assert_eq!(r.total, 0);
    assert!(names(&c, Filters { format: "modern".into(), ..Default::default() }).is_empty());
    assert!(names(&c, Filters { name: " b ".into(), ..Default::default() }).is_empty());
}

#[test]
fn nome_sottostringa_e_ordine() {
    let c = cat();
    assert_eq!(names(&c, Filters { name: "or".into(), ..Default::default() }), s(&["Ornithopter", "Emrakul, the Aeons Torn", "Forest"]));
    assert_eq!(names(&c, Filters { name: "BOLT".into(), ..Default::default() }), s(&["Lightning Bolt"]));
}

#[test]
fn nome_faccia_due() {
    let c = cat();
    assert_eq!(names(&c, Filters { name: "insectile".into(), ..Default::default() }), s(&["Delver of Secrets"]));
}

#[test]
fn colori() {
    let c = cat();
    assert_eq!(names(&c, Filters { colors: s(&["G"]), ..Default::default() }), s(&["Llanowar Elves"]));
    assert_eq!(
        names(&c, Filters { colors: s(&["C"]), ..Default::default() }),
        s(&["Black Lotus", "Emrakul, the Aeons Torn", "Forest", "Ornithopter"])
    );
    let ru = names(&c, Filters { colors: s(&["R", "U"]), ..Default::default() });
    for n in ["Fire", "Lightning Bolt", "Delver of Secrets"] {
        assert!(ru.contains(&n.to_string()), "{n}");
    }
}

#[test]
fn tipo() {
    let c = cat();
    let k = |t: &str| names(&c, Filters { kind: t.into(), ..Default::default() });
    assert_eq!(k("creature"), s(&["Delver of Secrets", "Emrakul, the Aeons Torn", "Llanowar Elves", "Ornithopter"]));
    assert_eq!(k("artifact"), s(&["Black Lotus", "Ornithopter"]));
    assert_eq!(k("land"), s(&["Forest"]));
}

#[test]
fn costo() {
    let c = cat();
    let k = |v: &[u8]| names(&c, Filters { costs: v.to_vec(), ..Default::default() });
    assert_eq!(k(&[0]), s(&["Black Lotus", "Forest", "Ornithopter"]));
    assert_eq!(k(&[7]), s(&["Emrakul, the Aeons Torn"]));
    assert_eq!(k(&[1, 4]), s(&["Delver of Secrets", "Fire", "Lightning Bolt", "Llanowar Elves"]));
}

#[test]
fn testo() {
    let c = cat();
    assert_eq!(
        names(&c, Filters { text: "Flying".into(), ..Default::default() }),
        s(&["Delver of Secrets", "Emrakul, the Aeons Torn", "Ornithopter"])
    );
    assert_eq!(names(&c, Filters { text: "3 damage".into(), ..Default::default() }), s(&["Lightning Bolt"]));
}

#[test]
fn formato() {
    let c = cat();
    assert!(names(&c, Filters { costs: vec![0], format: "vintage".into(), ..Default::default() }).contains(&"Black Lotus".to_string()));
    assert!(!names(&c, Filters { costs: vec![0], format: "legacy".into(), ..Default::default() }).contains(&"Black Lotus".to_string()));
    assert!(names(&c, Filters { text: "damage".into(), format: "pioneer".into(), ..Default::default() }).is_empty());
}

#[test]
fn combinati_in_and() {
    let c = cat();
    let f = Filters { kind: "creature".into(), costs: vec![1], colors: s(&["U"]), ..Default::default() };
    assert_eq!(names(&c, f), s(&["Delver of Secrets"]));
}

#[test]
fn limite() {
    let cards = (0..250)
        .map(|i| CatalogCard {
            name: format!("Card {i:03}"),
            names: vec![format!("card {i:03}")],
            types: vec!["creature — test".into()],
            text: String::new(),
            cmc: 1.0,
            colors: String::new(),
            legal: vec![],
        })
        .collect();
    let c = Catalog { cards };
    let r = c.search(&Filters { kind: "creature".into(), ..Default::default() });
    assert_eq!(r.names.len(), MAX_RESULTS);
    assert_eq!(MAX_RESULTS, 200);
    assert_eq!(r.total, 250);
    assert_eq!(r.names[0], "Card 000");
}

#[test]
fn mappa_formati() {
    assert_eq!(scryfall_format("Modern"), Some("modern"));
    assert_eq!(scryfall_format("Standard"), Some("standard"));
    assert_eq!(scryfall_format("duel-commander"), Some("duel"));
    assert_eq!(scryfall_format("Commander"), Some("commander"));
    for f in ["casual", "canadian-highlander", "forgetful-fish", "momir-basic", ""] {
        assert_eq!(scryfall_format(f), None, "{f}");
    }
}
