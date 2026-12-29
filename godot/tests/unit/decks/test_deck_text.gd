extends GutTest


func _names(list: Array) -> Array:
	return list.map(func(c): return c.name)


func _counts(list: Array) -> Array:
	return list.map(func(c): return c.count)


func _card(card_name: String, count: int, printing: String = "") -> DeckCard:
	var c := DeckCard.new()
	c.name = card_name
	c.count = count
	c.printing = printing
	return c


func _deck() -> Deck:
	var d := Deck.new()
	d.name = "Burn"
	d.main = [_card("Lightning Bolt", 4, "2x2:117"), _card("Mountain", 20)]
	d.sideboard = [_card("Duress", 2, "m19:94")]
	return d


func test_parse_plain() -> void:
	var r := DeckText.parse("4 Lightning Bolt\n4x Counterspell\n2X Island\nForest\n# a comment\n// Creatures\n")
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Counterspell", "Island", "Forest"])
	assert_eq(_counts(r["main"]), [4, 4, 2, 1])
	assert_eq(r["sideboard"], [])
	assert_eq(r["commanders"], [])
	assert_eq(r["companion"], "")
	assert_eq(r["errors"], [])


func test_parse_mtga_with_set() -> void:
	var r := DeckText.parse("Deck\n4 Lightning Bolt (2X2) 117\n2 Fire // Ice (MH2) 290\n20 Mountain\n\nSideboard\n2 Duress (M19) 94\n")
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Fire", "Mountain"])
	assert_eq(r["main"][0].printing, "2x2:117")
	assert_eq(r["main"][1].printing, "mh2:290")
	assert_eq(r["main"][2].printing, "")
	assert_eq(_names(r["sideboard"]), ["Duress"])
	assert_eq(r["sideboard"][0].printing, "m19:94")
	assert_eq(r["errors"], [])


func test_parse_mtgo_blank_line_sideboard() -> void:
	var r := DeckText.parse("4 Lightning Bolt\n20 Mountain\n\n3 Duress\n1 Smash to Smithereens\n")
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Mountain"])
	assert_eq(_names(r["sideboard"]), ["Duress", "Smash to Smithereens"])
	assert_eq(_counts(r["sideboard"]), [3, 1])
	assert_eq(r["commanders"], [])
	# Export MTGO di un commander: 99 carte, riga vuota, il comandante (totale 100).
	var c := DeckText.parse("99 Forest\n\n1 Azusa, Lost but Seeking\n")
	assert_eq(c["commanders"], ["Azusa, Lost but Seeking"])
	assert_eq(c["sideboard"], [])
	assert_eq(_counts(c["main"]), [99])
	# 60 + 15: il secondo blocco è il sideboard.
	var full := DeckText.parse("4 Lightning Bolt\n36 Goblin Guide\n20 Mountain\n\n4 Duress\n11 Smash to Smithereens\n")
	assert_eq(_names(full["main"]), ["Lightning Bolt", "Goblin Guide", "Mountain"])
	assert_eq(_names(full["sideboard"]), ["Duress", "Smash to Smithereens"])
	# 20 + 24 (creature, riga vuota, terre): il secondo blocco non è un sideboard, tutto nel main.
	var split := DeckText.parse("20 Goblin Guide\n\n24 Mountain\n")
	assert_eq(_names(split["main"]), ["Goblin Guide", "Mountain"])
	assert_eq(_counts(split["main"]), [20, 24])
	assert_eq(split["sideboard"], [])
	# Più di 15 copie dopo la riga vuota: tutto nel main.
	var big := DeckText.parse("40 Mountain\n\n16 Duress\n")
	assert_eq(big["sideboard"], [])
	assert_eq(_counts(big["main"]), [40, 16])
	# Più di due blocchi (lista raggruppata): tutto nel main, come il sito.
	var g := DeckText.parse("4 Lightning Bolt\n\n4 Duress\n\n20 Mountain\n")
	assert_eq(_names(g["main"]), ["Lightning Bolt", "Duress", "Mountain"])
	assert_eq(g["sideboard"], [])


func test_parse_sections_commander_companion() -> void:
	var text := "About\nName My Deck\n\nCommander\n1 Atraxa, Praetors’ Voice\n\nCompanion\n1 Lurrus of the Dream-Den\n\nDeck\n98 Forest\n\nSideboard:\n1 Island\n"
	var r := DeckText.parse(text)
	assert_eq(r["name"], "My Deck")
	assert_eq(r["commanders"], ["Atraxa, Praetors' Voice"])
	assert_eq(r["companion"], "Lurrus of the Dream-Den")
	assert_eq(_names(r["main"]), ["Forest"])
	# Il compagno sta nel sideboard (come il sito: `Companion` → sideboard).
	assert_eq(_names(r["sideboard"]), ["Lurrus of the Dream-Den", "Island"])
	assert_eq(r["errors"], [])


func test_parse_merges_duplicates() -> void:
	var r := DeckText.parse("2 Lightning Bolt\n2x Lightning Bolt (2X2) 117\nLightning Bolt\n1 Jace, the Mind Sculptor\n1 Jace,the Mind Sculptor\n")
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Jace, the Mind Sculptor"])
	assert_eq(_counts(r["main"]), [5, 2])
	# La prima stampa trovata resta sulla carta sommata.
	assert_eq(r["main"][0].printing, "2x2:117")


func test_parse_bad_lines_reported() -> void:
	var r := DeckText.parse("4 Lightning Bolt\n4\nxx Forest\n4 \n0 Island\nx\n20 Mountain\n")
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Mountain"])
	assert_eq(_counts(r["main"]), [4, 20])
	assert_eq(r["errors"], [
		{"line": 2, "text": "4"},
		{"line": 3, "text": "xx Forest"},
		{"line": 4, "text": "4 "},
		{"line": 5, "text": "0 Island"},
		{"line": 6, "text": "x"},
	])


func test_parse_other_site_headers_and_foil_marks() -> void:
	var r := DeckText.parse("Creatures (4)\n4 Goblin Guide *F*\nLands (20):\n20 Mountain\nSIDEBOARD:\nSB: 2 Duress\n")
	assert_eq(_names(r["main"]), ["Goblin Guide", "Mountain"])
	assert_eq(_names(r["sideboard"]), ["Duress"])
	assert_eq(r["errors"], [])


func test_parse_mtgo_dek_and_forge_dck() -> void:
	var dek := "<?xml version=\"1.0\"?>\n<Deck>\n<Cards CatID=\"1\" Quantity=\"4\" Sideboard=\"false\" Name=\"Lightning Bolt\" />\n<Cards CatID=\"2\" Quantity=\"2\" Sideboard=\"true\" Name=\"Duress\" />\n<Cards Quantity=\"oops\" />\n</Deck>"
	var r := DeckText.parse(dek)
	assert_eq(_names(r["main"]), ["Lightning Bolt"])
	assert_eq(_names(r["sideboard"]), ["Duress"])
	assert_eq(r["errors"], [{"line": 5, "text": "<Cards Quantity=\"oops\" />"}])
	var dck := DeckText.parse("[metadata]\nName=Burn\n[Main]\n4 Lightning Bolt|2X2|1\nbad line\n[Sideboard]\n2 Duress\n")
	assert_eq(dck["name"], "Burn")
	assert_eq(_names(dck["main"]), ["Lightning Bolt"])
	assert_eq(_names(dck["sideboard"]), ["Duress"])
	assert_eq(dck["errors"], [{"line": 5, "text": "bad line"}])


func test_export_text_roundtrip() -> void:
	var d := _deck()
	var text := DeckText.export(d, "text")
	assert_eq(text, "4 Lightning Bolt (2X2) 117\n20 Mountain\n\nSideboard\n2 Duress (M19) 94")
	var r := DeckText.parse(text)
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Mountain"])
	assert_eq(_counts(r["main"]), [4, 20])
	assert_eq(r["main"][0].printing, "2x2:117")
	assert_eq(r["sideboard"][0].printing, "m19:94")
	# Con i comandanti: sezioni Commander e Deck.
	var c := Deck.new()
	c.commanders = ["Azusa, Lost but Seeking"]
	c.main = [_card("Forest", 99)]
	assert_eq(DeckText.export(c, "text"), "Commander\n1 Azusa, Lost but Seeking\n\nDeck\n99 Forest")
	var rc := DeckText.parse(DeckText.export(c, "text"))
	assert_eq(rc["commanders"], ["Azusa, Lost but Seeking"])
	assert_eq(_counts(rc["main"]), [99])
	assert_eq(DeckText.export(Deck.new(), "text"), "")


func test_export_mtgo_sideboard_block() -> void:
	var d := _deck()
	d.commanders = ["Azusa, Lost but Seeking"]
	assert_eq(DeckText.export(d, "mtgo"),
		"4 Lightning Bolt\n20 Mountain\n\n2 Duress\n1 Azusa, Lost but Seeking")
	var plain := _deck()
	plain.sideboard = []
	assert_eq(DeckText.export(plain, "mtgo"), "4 Lightning Bolt\n20 Mountain")


func test_export_mtga_uses_printing() -> void:
	assert_eq(DeckText.export(_deck(), "mtga"),
		"Deck\n4 Lightning Bolt (2X2) 117\n20 Mountain\n\nSideboard\n2 Duress (M19) 94")
	var side_only := Deck.new()
	side_only.sideboard = [_card("Duress", 1)]
	assert_eq(DeckText.export(side_only, "mtga"), "Deck\n\nSideboard\n1 Duress")


func test_link_source() -> void:
	assert_eq(DeckText.link_source("https://moxfield.com/decks/abc"), "moxfield")
	assert_eq(DeckText.link_source("https://www.moxfield.com/decks/abc"), "moxfield")
	assert_eq(DeckText.link_source("archidekt.com/decks/123/x"), "archidekt")
	assert_eq(DeckText.link_source("https://www.mtggoldfish.com/deck/1"), "mtggoldfish")
	assert_eq(DeckText.link_source("http://tappedout.net/mtg-decks/x/"), "tappedout")
	assert_eq(DeckText.link_source("https://www.mtgtop8.com/event?e=1&d=2"), "mtgtop8")
	assert_eq(DeckText.link_source("https://deckstats.net/decks/1/2"), "deckstats")
	assert_eq(DeckText.link_source("https://notmoxfield.com/decks/abc"), "")
	assert_eq(DeckText.link_source("https://moxfield.com.evil.example/decks"), "")
	assert_eq(DeckText.link_source("ftp://moxfield.com/decks/abc"), "")
	assert_eq(DeckText.link_source(""), "")


func test_export_mtga_companion_roundtrip() -> void:
	var d := Deck.new()
	d.commanders = ["Jegantha, the Wellspring"]
	d.companion = "Lurrus of the Dream-Den"
	d.main = [_card("Lightning Bolt", 1, "2x2:117"), _card("Mountain", 97)]
	d.sideboard = [_card("Lurrus of the Dream-Den", 1, "iko:226"), _card("Duress", 1)]
	var text := DeckText.export(d, "mtga")
	assert_eq(text, "Commander\n1 Jegantha, the Wellspring\n\nCompanion\n1 Lurrus of the Dream-Den (IKO) 226\n\nDeck\n1 Lightning Bolt (2X2) 117\n97 Mountain\n\nSideboard\n1 Lurrus of the Dream-Den (IKO) 226\n1 Duress")
	var r := DeckText.parse(text)
	assert_eq(r["commanders"], d.commanders)
	assert_eq(r["companion"], d.companion)
	var back := Deck.new()
	back.commanders.assign(r["commanders"])
	back.companion = r["companion"]
	back.main = r["main"]
	back.sideboard = r["sideboard"]
	assert_eq(_counts(r["sideboard"]), [1, 1])
	assert_eq(DeckText.export(back, "mtga"), text)
	# L'export "text" resta quello del sito: niente sezione Companion.
	assert_false(DeckText.export(d, "text").contains("Companion"))


func test_parse_bom_crlf_nbsp() -> void:
	var r := DeckText.parse("\uFEFFDeck\r\n4\u00A0Lightning Bolt\r\n20 Mountain\r\n\r\nSideboard\r\n2 Duress\r\n")
	assert_eq(_names(r["main"]), ["Lightning Bolt", "Mountain"])
	assert_eq(_counts(r["main"]), [4, 20])
	assert_eq(_names(r["sideboard"]), ["Duress"])
	assert_eq(r["errors"], [])
	var dek := DeckText.parse("\uFEFF<?xml version=\"1.0\"?>\r\n<Deck>\r\n<Cards CatID=\"1\" Quantity=\"4\" Sideboard=\"false\" Name=\"Lightning Bolt\" />\r\n</Deck>")
	assert_eq(_names(dek["main"]), ["Lightning Bolt"])
	assert_eq(_counts(dek["main"]), [4])
