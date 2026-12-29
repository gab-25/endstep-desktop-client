extends GutTest
## Task 18: formati di un deck come `Ee` di `deckFormats` (elenco statico più il catalogo del
## server), gruppi e descrizioni del sito, formati recenti, nomi del catalogo.

const SERVER := [
	{"id": "Standard", "displayName": "Standard"},
	{"id": "Premodern", "displayName": "Premodern", "gameType": "Constructed"},
	{"id": "pauper-commander", "displayName": "Pauper Commander", "managed": true, "policyProfileId": "pauper-commander"},
	{"id": "momir-basic", "displayName": "Momir Basic"},
	{"id": "Commander", "displayName": "Commander"},
	{"id": "gladiator", "displayName": "Gladiator", "pointsEnabled": true},
]


func test_choices_static_then_server() -> void:
	var c := FormatChoices.choices(SERVER)
	var labels: Array = c.map(func(x: Dictionary) -> String: return x["label"])
	assert_eq(labels.slice(0, 14), Formats.DECK_FORMATS.map(func(f: Dictionary) -> String: return f["label"]))
	assert_eq(labels.slice(14), ["Premodern", "Pauper Commander", "Gladiator"], "solo quelli nuovi, senza Momir")
	var pc := FormatChoices.find(c, "Pauper Commander")
	assert_eq([pc["bucket"], pc["format_id"], pc["group"]], ["commander", "pauper-commander", "Commander and variants"])
	assert_eq(FormatChoices.find(c, "Casual / no banlist")["desc"], "Any cards, no ban list")
	assert_eq(FormatChoices.find(c, "Canadian Highlander")["group"], "Other games")
	assert_eq(FormatChoices.find(c, "Draft")["group"], "Limited")
	assert_eq(FormatChoices.find(c, "Freeplay")["desc"], "Any cards, no deck rules")
	assert_eq(FormatChoices.find(c, "Premodern")["group"], "Constructed")
	assert_eq(FormatChoices.choices([]).size(), 14, "senza catalogo l'elenco statico")


func test_labels_recent_and_companion() -> void:
	assert_eq(FormatChoices.deck_label("constructed", "", SERVER), "")
	assert_eq(FormatChoices.deck_label("constructed", "casual", SERVER), "Casual / no banlist")
	assert_eq(FormatChoices.deck_label("commander", "pauper-commander", SERVER), "Pauper Commander")
	assert_eq(FormatChoices.deck_label("constructed", "oddball", SERVER), "oddball")
	assert_true(FormatChoices.is_static("Pauper"))
	assert_false(FormatChoices.is_static("Premodern"))
	assert_true(FormatChoices.has_companion(SERVER, "gladiator"))
	assert_true(FormatChoices.has_companion(SERVER, "pauper-commander"))
	assert_false(FormatChoices.has_companion(SERVER, "Standard"))
	var decks: Array = []
	for r in [["a", "Pauper", "2026-12-29"], ["b", "", "2026-12-30"], ["c", "Modern", "2026-12-28"],
			["d", "Pauper", "2026-12-27"], ["e", "Legacy", "2026-12-26"], ["f", "Vintage", "2026-12-25"]]:
		decks.append(Deck.from_dict({"id": r[0], "format": "constructed", "formatId": r[1] if r[1] != "" else null,
			"updatedAt": r[2]}))
	assert_eq(FormatChoices.recent(decks), ["Pauper", "Modern", "Legacy"])
	var c := FormatChoices.choices([])
	assert_eq(FormatChoices.filter(c, "commons").map(func(x: Dictionary) -> String: return x["label"]), ["Pauper"],
		"anche nella descrizione")
