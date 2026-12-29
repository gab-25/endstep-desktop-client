extends GutTest


func _deck(bucket: String, fid: String) -> Deck:
	return Deck.from_dict({"id": "D", "format": bucket, "formatId": fid})


func test_all_formats_from_site() -> void:
	var pairs := []
	for f in Formats.ALL:
		pairs.append([f["bucket"], f["format_id"], f["label"]])
	assert_eq(pairs, [
		["constructed", "casual", "Casual / no banlist"],
		["constructed", "Standard", "Standard"],
		["constructed", "Pioneer", "Pioneer"],
		["constructed", "Modern", "Modern"],
		["constructed", "Legacy", "Legacy"],
		["constructed", "Vintage", "Vintage"],
		["constructed", "Pauper", "Pauper"],
		["commander", "Commander", "Commander"],
		["constructed", "canadian-highlander", "Canadian Highlander"],
		["commander", "duel-commander", "Duel Commander"],
		["constructed", "momir-basic", "Momir Basic"],
		["constructed", "forgetful-fish", "Forgetful Fish"],
		["draft", "casual", "Draft"],
		["sealed", "casual", "Sealed"],
		["freeplay", "casual", "Freeplay"],
	])


func test_label() -> void:
	assert_eq(Formats.label("constructed", "casual"), "Casual / no banlist")
	assert_eq(Formats.label("constructed", "Pauper"), "Pauper")
	assert_eq(Formats.label("commander", "duel-commander"), "Duel Commander")
	assert_eq(Formats.label("draft", "casual"), "Draft")
	assert_eq(Formats.label("constructed", "Premodern"), "Premodern", "sconosciuto: il formatId")
	assert_eq(Formats.label("freeplay", ""), "Freeplay", "formatId vuoto vale casual")


func test_label_booster_is_draft() -> void:
	# I tavoli draft hanno `config.format: "booster"` (U14, lobbies_get): il sito mostra "Draft".
	assert_eq(Formats.label("booster", "casual"), "Draft")
	assert_eq(Formats.label("booster", ""), "Draft")


func test_deck_fits_table_rules() -> void:
	assert_true(Formats.deck_fits_table(_deck("constructed", "Pauper"), "constructed", "casual"))
	assert_false(Formats.deck_fits_table(_deck("commander", "Commander"), "constructed", "casual"))
	assert_true(Formats.deck_fits_table(_deck("draft", "casual"), "freeplay", "casual"))
	assert_false(Formats.deck_fits_table(_deck("constructed", "Modern"), "constructed", "Pauper"))
	assert_true(Formats.deck_fits_table(_deck("constructed", "casual"), "constructed", "Pauper"))
	assert_true(Formats.deck_fits_table(_deck("constructed", "Modern"), "constructed", "Modern"))
	assert_false(Formats.deck_fits_table(_deck("commander", "duel-commander"), "commander", "Commander"))
	assert_true(Formats.deck_fits_table(_deck("sealed", "casual"), "sealed", "casual"))
	# Momir Basic non usa il deck: il sito accetta ogni deck (gameFormats `n`).
	assert_true(Formats.deck_fits_table(_deck("commander", "Commander"), "constructed", "momir-basic"))


func test_vs_bot_config_exact() -> void:
	assert_eq(Formats.table_config("vs_bot"), {"podSize": 2, "formatId": "casual",
		"format": "constructed", "gamesPerMatch": 1, "vsBot": true, "aiOpponent": true})


func test_table_configs() -> void:
	assert_eq(Formats.table_config("constructed"),
		{"podSize": 2, "formatId": "casual", "format": "constructed"})
	assert_eq(Formats.table_config("constructed", "Pauper"),
		{"podSize": 2, "formatId": "Pauper", "format": "constructed"})
	assert_eq(Formats.table_config("commander"),
		{"podSize": 2, "formatId": "Commander", "format": "commander"})
	assert_eq(Formats.table_config("commander", "duel-commander"),
		{"podSize": 2, "formatId": "duel-commander", "format": "commander"})
	assert_eq(Formats.table_config("commander", "Pauper"),
		{"podSize": 2, "formatId": "Commander", "format": "commander"})
	assert_eq(Formats.table_config("momir"),
		{"podSize": 2, "formatId": "momir-basic", "format": "constructed", "gamesPerMatch": 1})
	assert_eq(Formats.table_config("forgetful_fish"),
		{"podSize": 2, "formatId": "forgetful-fish", "format": "constructed", "gamesPerMatch": 1})
	assert_eq(Formats.table_config("freeplay"),
		{"podSize": 2, "formatId": "casual", "format": "freeplay"})
	assert_eq(Formats.table_config("sealed"),
		{"podSize": 8, "formatId": "casual", "format": "sealed", "draftTournament": false})
	assert_eq(Formats.table_config("draft"), {"podSize": 8, "formatId": "casual",
		"format": "booster", "draftTournament": false, "deckBuildMinutes": 30, "packsPerPlayer": 3,
		"cardsPerPack": 15, "pickTimerSeconds": 60})
	assert_eq(Formats.table_config("nope"), {})
	for k in Formats.TABLE_KINDS:
		assert_false(Formats.table_config(k).is_empty(), k)


func test_table_config_is_a_copy() -> void:
	var a := Formats.table_config("vs_bot")
	a["podSize"] = 4
	assert_eq(Formats.table_config("vs_bot")["podSize"], 2)


## Gli stessi casi di test_bot_match.gd: lobby_config passa da Formats senza cambiare i corpi.
func test_lobby_config_unchanged() -> void:
	var casual := {"podSize": 2, "formatId": "casual", "format": "constructed"}
	var cmd := {"podSize": 2, "formatId": "Commander", "format": "commander"}
	var free := {"podSize": 2, "formatId": "casual", "format": "freeplay"}
	var cases := [
		[{"format": "constructed", "formatId": "casual"}, casual],
		[{"format": "constructed", "formatId": "Standard"}, casual],
		[{"format": "constructed", "formatId": "Pauper"}, casual],
		[{"format": "constructed", "formatId": "Modern"}, casual],
		[{"format": "constructed", "formatId": "canadian-highlander"}, casual],
		[{"format": "", "formatId": ""}, casual],
		[{}, casual],
		[{"format": "commander", "formatId": "Commander", "commanders": 1}, cmd],
		[{"format": "commander", "formatId": ""}, cmd],
		[{"format": "commander", "formatId": "duel-commander", "commanders": 1},
			{"podSize": 2, "formatId": "duel-commander", "format": "commander"}],
		[{"format": "constructed", "formatId": "casual", "commanders": 1}, cmd],
		[{"format": "draft", "formatId": "casual"}, free],
		[{"format": "sealed", "formatId": "casual"}, free],
		[{"format": "freeplay", "formatId": "casual", "commanders": 1}, free],
	]
	for c in cases:
		assert_eq(BotMatch.lobby_config(c[0]), c[1], str(c[0]))


## "Set format…" dell'elenco dei deck: i formati di deck del sito (`p` di `gameFormats`), cioè
## `ALL` senza Momir Basic, che non è un formato di deck.
func test_deck_formats_without_momir() -> void:
	var ids := []
	for f in Formats.DECK_FORMATS:
		ids.append(f["bucket"] + ":" + f["format_id"])
	assert_false("constructed:momir-basic" in ids)
	assert_eq(Formats.DECK_FORMATS.size(), Formats.ALL.size() - 1)
	assert_eq(ids, ["constructed:casual", "constructed:Standard", "constructed:Pioneer",
		"constructed:Modern", "constructed:Legacy", "constructed:Vintage", "constructed:Pauper",
		"commander:Commander", "constructed:canadian-highlander", "commander:duel-commander",
		"constructed:forgetful-fish", "draft:casual", "sealed:casual", "freeplay:casual"])


## Etichetta del formato di un deck nell'elenco (`h` di `gameFormats`): senza formatId "".
func test_deck_label() -> void:
	assert_eq(Formats.deck_label("constructed", ""), "")
	assert_eq(Formats.deck_label("constructed", "Pauper"), "Pauper")
	assert_eq(Formats.deck_label("commander", "Commander"), "Commander")
	assert_eq(Formats.deck_label("constructed", "Premodern"), "Premodern")
