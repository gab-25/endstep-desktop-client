extends GutTest
## Editor dei deck, Task 18: colonna di ricerca (clic e filtri per colore), menu della carta con
## "Change printing…", copertina, "Make commander" solo nei formati commander, formato con il
## catalogo del server e legalità dal vivo ("Checking…", "Legal in", "Not legal · N issues"),
## ritorno al tavolo. `Decks`, `CardCatalog`, `CardSearch` e `DeckLegality` finti, nessuna rete.

const FIX := "res://tests/fixtures/decks/elves_mockup.json"
const DeckFakes := preload("res://tests/helpers/deck_fakes.gd")


class FakeDecks extends Node:
	signal list_changed()
	signal deck_saved(id: String)
	signal save_failed(id: String, message: String)
	signal deck_deleted(id: String)
	signal put_saved(id: String)
	signal formats_changed()
	var fix: Dictionary = {}
	var saves: Array[Deck] = []
	var covers: Array = []
	var cover_ok := true
	var catalog_calls := 0
	var server_formats: Array = []
	var known: Array = []
	var hold := false
	var last_error := ""
	func fetch(_id: String) -> Deck:
		await get_tree().process_frame
		return Deck.from_dict(fix["deck"])
	func save(deck: Deck) -> void:
		saves.append(deck)
	func is_saving(_id: String) -> bool:
		return false
	func set_cover(id: String, cover: Variant) -> bool:
		covers.append([id, cover])
		await get_tree().process_frame
		return cover_ok
	func format_catalog() -> Array:
		catalog_calls += 1
		await get_tree().process_frame
		while hold:
			await get_tree().process_frame
		if known != server_formats:
			known = server_formats
			formats_changed.emit()
		return known
	func formats_known() -> Array:
		return known


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	signal info_ready(card_name: String)
	var data: Dictionary = {}
	var requested: Array = []
	func info(n: String) -> Dictionary:
		return data.get(n, {})
	func request(names: Array) -> void:
		requested.append_array(names)
	func is_pending(_n: String) -> bool:
		return false
	func texture(_n: String, _size: String = "normal") -> Texture2D:
		return default_tex
	var print_tex: Texture2D = null
	var default_tex: Texture2D = null
	var print_ids: Array = []
	func printing_texture(id: String, _url: String, _size: String = "normal") -> Texture2D:
		print_ids.append(id)
		return print_tex
	func placeholder() -> Texture2D:
		return null


class FakeShell extends Node:
	var toasts: Array = []
	var actions: Array = []
	var tables: Array = []
	var shown: Array = []
	func show_toast(text: String, a: String = "", c: Callable = Callable(), _s: float = 5.0) -> Variant:
		toasts.append(text)
		actions.append([text, a, c])
		return null
	func open_table(id: String) -> void:
		tables.append(id)
	func show_screen(id: String) -> void:
		shown.append(id)
	func current_screen() -> Control:
		return null


var decks: FakeDecks
var catalog: FakeCatalog
var shell: FakeShell
var search: DeckFakes.FakeSearch
var legality: DeckFakes.FakeLegality


func before_each() -> void:
	var fix: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIX))
	decks = FakeDecks.new()
	decks.fix = fix
	add_child_autofree(decks)
	catalog = FakeCatalog.new()
	catalog.data = fix["info"]
	add_child_autofree(catalog)
	shell = FakeShell.new()
	add_child_autofree(shell)
	search = DeckFakes.FakeSearch.new()
	legality = DeckFakes.FakeLegality.new()


func _editor(back: Dictionary = {}) -> DeckEditor:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.shell = shell
	e.search = search
	e.legality = legality
	e.save_delay = 0.05
	add_child_autofree(e)
	await e.open("d1", back)
	await wait_process_frames(2)
	return e


func test_search_click_adds_to_active_zone() -> void:
	var e: DeckEditor = await _editor()
	var p := e.search_panel()
	assert_not_null(p)
	assert_true(e.search_slot().visible, "la colonna di ricerca c'è")
	assert_eq(p.field().placeholder_text, tr("Add a card, e.g. 4 Lightning Bolt"))
	assert_eq(p.field().tooltip_text, tr("Add a card by name"))
	p.field().text_changed.emit("Lys")
	assert_eq(search.searches, [["Lys", []]], "una ricerca per testo, senza filtro")
	assert_eq(search.autocompletes, [], "mai anche l'autocompletamento sullo stesso campo")
	search.results.emit("Lys", ["Lys Alana Huntmaster", "Elvish Visionary"])
	assert_eq(p.shown_names(), ["Lys Alana Huntmaster", "Elvish Visionary"])
	# Risposta superata: si scarta.
	search.results.emit("Ly", ["Lightning Bolt"])
	assert_eq(p.shown_names(), ["Lys Alana Huntmaster", "Elvish Visionary"])
	assert_true(p.zone_button("main").button_pressed)
	p.add_card("Lys Alana Huntmaster")
	assert_eq(e.draft().copies("Lys Alana Huntmaster", "main"), 1)
	p.zone_button("sideboard").pressed.emit()
	assert_eq(p.zone, "sideboard")
	p.add_card("Elvish Visionary")
	assert_eq(e.draft().copies("Elvish Visionary", "sideboard"), 1)
	assert_eq(e.draft().copies("Elvish Visionary", "main"), 0)
	# Trascinata su una pila: una copia nel main; sulla sideboard: in sideboard.
	var data := {"kind": PileColumn.DRAG_KIND, "name": "Elvish Visionary", "zone": PileColumn.SEARCH_ZONE}
	var col := e.piles().column_with("Forest")
	assert_true(col._can_drop_data(Vector2.ZERO, data))
	col._drop_data(Vector2.ZERO, data)
	assert_eq(e.draft().copies("Elvish Visionary", "main"), 1)
	assert_true(e.sideboard()._can_drop_data(Vector2.ZERO, data))
	e.sideboard()._drop_data(Vector2.ZERO, data)
	assert_eq(e.draft().copies("Elvish Visionary", "sideboard"), 2)
	await wait_until(func() -> bool: return decks.saves.size() > 0, 2.0)
	assert_eq(decks.saves.size(), 1, "le aggiunte si salvano insieme, dopo il ritardo")
	assert_eq(decks.saves[0].count("main"), 62)


func test_color_filter_buttons() -> void:
	catalog.data["Lys Alana Huntmaster"] = {"name": "Lys Alana Huntmaster", "colors": ["G"]}
	catalog.data["Lightning Bolt"] = {"name": "Lightning Bolt", "colors": ["R"]}
	catalog.data["Ornithopter"] = {"name": "Ornithopter", "colors": []}
	catalog.data["Boros Charm"] = {"name": "Boros Charm", "colors": ["R", "W"]}
	var e: DeckEditor = await _editor()
	var p := e.search_panel()
	p.set_query("li")
	var names := ["Lys Alana Huntmaster", "Lightning Bolt", "Ornithopter", "Boros Charm", "Unknown Thing"]
	search.results.emit("li", names)
	assert_eq(catalog.requested.slice(-5), names, "i colori si chiedono a CardCatalog")
	assert_eq(p.shown_names(), names, "senza filtro tutti")
	for code in ["W", "U", "B", "R", "G", "C"]:
		assert_not_null(p.pip(code), code)
	assert_eq(p.pip("G").tooltip_text, tr("Green"))
	p.pip("G").toggled.emit(true)
	assert_eq(p.colors(), ["G"])
	assert_eq(p.shown_names(), ["Lys Alana Huntmaster"])
	p.pip("R").toggled.emit(true)
	assert_eq(p.shown_names(), ["Lys Alana Huntmaster", "Lightning Bolt", "Boros Charm"])
	p.pip("G").toggled.emit(false)
	p.pip("R").toggled.emit(false)
	p.pip("C").toggled.emit(true)
	assert_eq(p.shown_names(), ["Ornithopter"], "C = incolore; i nomi senza dati restano fuori")
	assert_eq(search.searches.size(), 1, "i filtri non chiedono nulla al server")
	p.set_color("C", false)
	assert_eq(p.shown_names().size(), 5)


func test_change_printing_sets_printing() -> void:
	search.prints["Llanowar Elves"] = [
		{"id": "s1", "set": "dom", "set_name": "Dominaria", "collector_number": "168", "printing": "dom:168",
			"image": "https://cards.scryfall.io/normal/a.jpg"},
		{"id": "s2", "set": "m19", "set_name": "Core Set 2019", "collector_number": "314", "printing": "m19:314",
			"image": "https://cards.scryfall.io/normal/b.jpg"},
	]
	var e: DeckEditor = await _editor()
	e.open_card_menu("Llanowar Elves", "main", Vector2(200, 200))
	var labels := e.card_menu_labels()
	assert_eq(labels, [tr("%d in the main deck") % 3, tr("One fewer"), tr("One more"),
		tr("Move 1 to the %s") % tr("sideboard"), tr("Move all %d to the %s") % [3, tr("sideboard")],
		tr("Use as cover art"), tr("Change printing…"), tr("Remove from the deck")])
	assert_true(e.choose_card_menu(tr("Change printing…")))
	var picker := e.art_picker()
	assert_true(picker.visible)
	assert_eq(picker.heading(), tr("Change printing"))
	assert_eq(picker.sub_text(), tr("%s. Your opponent sees it too.") % "Llanowar Elves")
	await wait_process_frames(3)
	assert_eq(search.printing_calls, ["Llanowar Elves"])
	assert_eq(picker.shown_printings(), ["dom:168", "m19:314"])
	picker.filter_field().text = "core"
	picker.filter_field().text_changed.emit("core")
	assert_eq(picker.shown_printings(), ["m19:314"], "filtro per set")
	picker.choose("m19:314")
	assert_false(picker.visible)
	var card: DeckCard = e.draft().cards("main").filter(func(c: DeckCard) -> bool: return c.name == "Llanowar Elves")[0]
	assert_eq(card.printing, "m19:314")
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1)
	var saved: DeckCard = decks.saves[0].main.filter(func(c: DeckCard) -> bool: return c.name == "Llanowar Elves")[0]
	assert_eq([saved.set_code, saved.collector_number], ["m19", "314"])
	# "Use default art" torna alla stampa predefinita.
	e.open_card_menu("Llanowar Elves", "main", Vector2(200, 200))
	e.choose_card_menu(tr("Change printing…"))
	await wait_process_frames(3)
	picker.choose("")
	assert_eq(card.printing, "")


## Fix finale (I3): la stampa scelta si vede nelle pile e nella galleria (`printing_texture` con lo
## `scryfallId` della stampa); le stampe si chiedono una volta per nome, nel frattempo l'immagine
## predefinita.
func test_chosen_printing_shown_in_piles() -> void:
	catalog.default_tex = PlaceholderTexture2D.new()
	catalog.print_tex = PlaceholderTexture2D.new()
	search.prints["Llanowar Elves"] = [
		{"id": "s1", "set": "dom", "set_name": "Dominaria", "collector_number": "168", "printing": "dom:168",
			"image": "https://cards.scryfall.io/normal/a.jpg"},
		{"id": "s2", "set": "m19", "set_name": "Core Set 2019", "collector_number": "314", "printing": "m19:314",
			"image": "https://cards.scryfall.io/normal/b.jpg"}]
	var e: DeckEditor = await _editor()
	e.draft().set_printing("Llanowar Elves", "m19:314")
	await wait_process_frames(2)
	var col := e.piles().column_with("Llanowar Elves")
	var card: DeckCard = col.cards.filter(func(c: DeckCard) -> bool: return c.name == "Llanowar Elves")[0]
	await wait_process_frames(3)
	assert_eq(search.printing_calls, ["Llanowar Elves"], "una richiesta per nome")
	assert_eq(col.texture_of.call(card), catalog.print_tex)
	assert_eq(catalog.print_ids[-1], "s2")
	var other: DeckCard = e.draft().cards("main").filter(func(c: DeckCard) -> bool: return c.name != "Llanowar Elves")[0]
	assert_eq(col.texture_of.call(other), catalog.default_tex, "senza stampa: l'immagine del nome")
	e.piles().set_layout("gallery")
	await wait_process_frames(2)
	col = e.piles().column_with("Llanowar Elves")
	assert_eq(col.texture_of.call(col.cards[0]), catalog.print_tex)
	assert_eq(search.printing_calls, ["Llanowar Elves"])
	# Stampa non ancora pronta (segnaposto): l'immagine predefinita.
	catalog.print_tex = null
	assert_eq(col.texture_of.call(col.cards[0]), catalog.default_tex)


func test_set_cover() -> void:
	var e: DeckEditor = await _editor()
	e.open_card_menu("Priest of Titania", "main", Vector2(100, 100))
	assert_true(e.choose_card_menu(tr("Use as cover art")))
	assert_eq(e.draft().deck().cover, "Priest of Titania")
	assert_true(e.draft().deck().cover_chosen)
	await wait_process_frames(3)
	assert_eq(decks.covers, [["d1", {"cardName": "Priest of Titania", "setCode": null, "collectorNumber": null}]])
	assert_eq(shell.toasts[-1], tr("Changed the cover."))
	assert_eq(decks.saves.size(), 0, "la copertina passa dal PATCH, non dal PUT")
	# Dalla griglia d'arte: "Automatic" in cima, poi una voce per carta.
	e.open_cover_picker()
	var art := e.art_picker()
	assert_true(art.visible)
	assert_eq(art.heading(), tr("Change cover"))
	assert_eq(art.sub_text(), "Elves")
	var keys := art.shown_printings()
	assert_eq(keys[0], "", "Automatic")
	assert_true("Forest" in keys and "Lignify" in keys)
	assert_eq(keys.size(), 1 + 16 + 6, "carte uniche di main e sideboard")
	assert_true(art.filter_field().visible, "oltre 12 carte: Find a card")
	art.choose("")
	await wait_process_frames(3)
	assert_eq(decks.covers[-1], ["d1", null])
	assert_false(e.draft().deck().cover_chosen)
	# Un errore rimette la copertina di prima.
	decks.cover_ok = false
	e.apply_cover({"cardName": "Forest", "setCode": null, "collectorNumber": null})
	assert_eq(e.draft().deck().cover, "Forest")
	await wait_process_frames(3)
	assert_eq(e.draft().deck().cover, "")
	assert_eq(shell.toasts[-1], tr("The cover could not be changed. Try again in a moment."))


func test_commander_option_only_in_commander_formats() -> void:
	var e: DeckEditor = await _editor()
	e.open_card_menu("Avenging Hunter", "main", Vector2(100, 100))
	assert_false(tr("Make commander") in e.card_menu_labels(), "Pauper non ha comandanti")
	e.open_card_menu("Lignify", "sideboard", Vector2(100, 100))
	assert_false(tr("Make companion") in e.card_menu_labels(), "senza catalogo nessun compagno")
	assert_true(tr("Move 1 to the %s") % tr("main deck") in e.card_menu_labels())
	assert_true(tr("Remove from the sideboard") in e.card_menu_labels())
	# Formato gestito dal server (come il sito, `managed`): il compagno dalla sideboard.
	decks.server_formats = [{"id": "Pauper", "displayName": "Pauper", "managed": true}]
	await decks.format_catalog()
	e.open_card_menu("Lignify", "sideboard", Vector2(100, 100))
	assert_true(e.choose_card_menu(tr("Make companion")))
	assert_eq(e.draft().deck().companion, "Lignify")
	assert_eq(shell.toasts[-1], tr("%s is your companion.") % "Lignify")
	e.open_card_menu("Lignify", "sideboard", Vector2(100, 100))
	assert_true(tr("Not the companion") in e.card_menu_labels())
	# Commander: "Make commander" porta la carta fuori dal main.
	e.draft().set_format("commander", "Commander")
	e.open_card_menu("Avenging Hunter", "main", Vector2(100, 100))
	assert_true(e.choose_card_menu(tr("Make commander")))
	assert_eq(e.draft().deck().commanders, ["Avenging Hunter"] as Array[String])
	assert_eq(e.draft().copies("Avenging Hunter", "main"), 3)
	e.open_card_menu("Avenging Hunter", "main", Vector2(100, 100))
	assert_false(tr("Make commander") in e.card_menu_labels(), "è già comandante")


## Review 1: il catalogo si legge sempre all'apertura, anche con un formato statico (Pauper), e
## il menu aperto prende "Make companion" quando arriva.
func test_catalog_read_on_open_updates_menu() -> void:
	decks.server_formats = [{"id": "Pauper", "displayName": "Pauper", "managed": true}]
	decks.hold = true
	var e: DeckEditor = await _editor()
	assert_eq(decks.catalog_calls, 1, "letto all'apertura anche per un formato statico")
	e.open_card_menu("Lignify", "sideboard", Vector2(100, 100))
	assert_false(tr("Make companion") in e.card_menu_labels(), "catalogo non ancora arrivato")
	decks.hold = false
	await wait_process_frames(4)
	assert_true(tr("Make companion") in e.card_menu_labels(), "il menu aperto si aggiorna")


## Review 1: "Remove from the deck" con il toast del sito e Undo (copie e stampa tornano).
func test_remove_toast_with_undo() -> void:
	var e: DeckEditor = await _editor()
	e.draft().set_printing("Quirion Ranger", "vis:117")
	e.open_card_menu("Quirion Ranger", "main", Vector2(100, 100))
	assert_true(e.choose_card_menu(tr("Remove from the deck")))
	assert_eq(e.draft().copies("Quirion Ranger", "main"), 0)
	assert_eq(shell.toasts[-1], tr("Removed %d %s.") % [4, "Quirion Ranger"])
	(shell.actions[-1][2] as Callable).call()
	assert_eq(e.draft().copies("Quirion Ranger", "main"), 4)
	var c: DeckCard = e.draft().cards("main").filter(func(x: DeckCard) -> bool: return x.name == "Quirion Ranger")[0]
	assert_eq(c.printing, "vis:117")
	await wait_seconds(0.12)


## Review 1: "4 Lightning Bolt" nel campo cerca "Lightning Bolt" e aggiunge 4 copie.
func test_search_count_prefix() -> void:
	var e: DeckEditor = await _editor()
	var p := e.search_panel()
	p.set_query("4 Lightning Bolt")
	assert_eq(search.searches[-1], ["Lightning Bolt", []])
	search.results.emit("Lightning Bolt", ["Lightning Bolt"])
	p.add_card("Lightning Bolt")
	assert_eq(e.draft().copies("Lightning Bolt", "main"), 4)
	assert_eq(CardSearchPanel.split_count("12x Forest"), [12, "Forest"])
	assert_eq(CardSearchPanel.split_count("Forest"), [1, "Forest"])
	await wait_seconds(0.12)


## Review 1: import nell'editor come `Rt` del sito: nome solo se il deck è "Untitled", con i
## comandanti cambia solo il bucket, toast "N cards imported from X.".
func test_import_in_editor_name_format_toast() -> void:
	decks.fix["deck"]["name"] = "Untitled"
	var e: DeckEditor = await _editor()
	var p := DeckText.parse("About\nName Slimefoot\n\nCommander\n1 Slimefoot and Squee\n\nDeck\n98 Forest")
	p["source_label"] = "your list"
	e.io_dialog().import_ready.emit(p)
	var d := e.draft().deck()
	assert_eq(d.name, "Slimefoot")
	assert_eq([d.format, d.format_id], ["commander", "Pauper"], "solo il bucket")
	assert_eq(d.commanders, ["Slimefoot and Squee"] as Array[String])
	assert_eq(shell.toasts[-1], tr("%d cards imported from %s.") % [99, "your list"])
	await wait_seconds(0.12)


func test_format_change_triggers_legality() -> void:
	decks.server_formats = [{"id": "Premodern", "displayName": "Premodern", "gameType": "Constructed"},
		{"id": "pauper-commander", "displayName": "Pauper Commander", "managed": true,
			"policyProfileId": "pauper-commander"},
		{"id": "momir-basic", "displayName": "Momir Basic"}]
	var e: DeckEditor = await _editor()
	assert_eq(legality.checks.size(), 1, "un controllo all'apertura")
	assert_eq(legality.checks[0][0].format_id, "Pauper")
	assert_eq(e.format_button().text, "Pauper")
	legality.send("Pauper", true, [], {"Pauper": {"legal": true, "issues": []},
		"Modern": {"legal": false, "issues": [{"code": "BANNED", "message": "x"}, {"code": "BANNED", "message": "y"}]}})
	e.format_button().pressed.emit()
	await wait_process_frames(3)
	var fp := e.format_picker()
	assert_true(fp.visible)
	assert_eq(fp.heading(), tr("Format"))
	var labels := fp.shown_labels()
	assert_eq(labels[0], "", "No format in cima")
	assert_true("Premodern" in labels, "formati del catalogo del server")
	assert_true("Pauper Commander" in labels)
	assert_false("Momir Basic" in labels, "Momir non è un formato di deck")
	assert_eq(fp.recent_labels(), ["Pauper"])
	assert_eq(fp.note_of("Pauper"), tr("Legal"))
	assert_eq(fp.note_of("Modern"), tr("%d issues") % 2)
	assert_eq(fp.note_of("Standard"), "")
	fp.pick("Modern")
	assert_false(fp.visible)
	assert_eq(e.draft().deck().format_id, "Modern")
	assert_eq(e.format_button().text, "Modern")
	assert_eq(legality.checks.size(), 2, "il cambio di formato rilancia la legalità")
	assert_eq(legality.checks[-1][0].format_id, "Modern")
	assert_eq(e.legal_text(), tr("Checking…"))
	assert_eq(shell.toasts[-1], tr("%s is now %s.") % ["Elves", "Modern"])
	# Undo dal toast.
	(shell.actions[-1][2] as Callable).call()
	assert_eq(e.draft().deck().format_id, "Pauper")
	# Un formato del server con il bucket commander.
	fp.pick("Pauper Commander")
	assert_eq([e.draft().deck().format, e.draft().deck().format_id], ["commander", "pauper-commander"])
	# "No format": il deck non commander resta senza verdetto proprio (Task 7).
	e.draft().set_format("constructed", "Pauper")
	fp.pick("")
	assert_eq(e.draft().deck().format_id, "")
	assert_eq(e.format_button().text, tr("Set format"))
	legality.send("casual", true)
	assert_eq(e.legal_text(), "", "nessun verdetto senza formato")
	await wait_seconds(0.12)


func test_legality_badge_states() -> void:
	var e: DeckEditor = await _editor()
	assert_eq(e.legal_text(), tr("Checking…"))
	legality.send("Pauper", true)
	assert_eq(e.legal_text(), "✓ " + tr("Legal in %s") % "Pauper")
	var issues := [{"cardName": "Avenging Hunter", "code": "RARITY", "message": "Avenging Hunter is not legal in Pauper (rare)"},
		{"code": "DECK_SIZE", "message": "The deck has 61 cards"}]
	legality.send("Pauper", false, issues)
	assert_eq(e.legal_text(), "! " + tr("Not legal · %s") % (tr("%d issues") % 2))
	assert_false(e.issues_box().visible, "l'elenco si apre con un clic")
	e.legal_button().pressed.emit()
	assert_true(e.issues_box().visible)
	assert_eq(e.issue_texts(), ["Avenging Hunter is not legal in Pauper (rare)", "The deck has 61 cards"])
	e.legal_button().pressed.emit()
	assert_false(e.issues_box().visible)
	legality.send("Pauper", null, [], {}, "Legality could not be checked.")
	assert_eq(e.legal_text(), tr("Legality could not be checked.") + " " + tr("Try again"))
	var before := legality.checks.size()
	e.legal_button().pressed.emit()
	assert_eq(legality.checks.size(), before + 1, "Try again rilancia il controllo")
	assert_eq(e.legal_text(), tr("Checking…"))
	# Una modifica: di nuovo "Checking…" fino al verdetto.
	legality.send("Pauper", true)
	e.draft().add("Forest")
	assert_eq(e.legal_text(), tr("Checking…"))
	await wait_seconds(0.12)


## "Fix it in the editor" dal tavolo: problemi aperti e "Back to the table".
func test_return_to_table_with_issues_open() -> void:
	var e: DeckEditor = await _editor({"kind": "table", "id": "t1", "issues": true})
	assert_true(e.back_button().visible)
	assert_eq(e.back_button().text, "← " + tr("Back to the table"))
	legality.send("Pauper", false, [{"cardName": "Avenging Hunter", "code": "RARITY", "message": "Avenging Hunter is rare"}])
	assert_true(e.issues_box().visible, "l'elenco dei problemi è già aperto")
	# "Remove it" toglie la carta.
	var rm: Button = null
	for b in e.issues_box().find_children("*", "Button", true, false):
		if (b as Button).text == tr("Remove it"):
			rm = b
	assert_not_null(rm)
	rm.pressed.emit()
	assert_eq(e.draft().copies("Avenging Hunter", "main"), 0)
	e.back_button().pressed.emit()
	assert_eq(shell.tables, ["t1"])
	assert_eq(decks.saves.size(), 1, "prima di tornare al tavolo si salva")
	# Senza tavolo il bottone non c'è.
	var e2: DeckEditor = await _editor()
	assert_false(e2.back_button().visible)


## Come `LocalCatalog`: conta le `ensure()`; mai pronto.
class EnsureLocal extends Node:
	signal state_changed(state: String)
	var ensures := 0
	func ensure() -> void:
		ensures += 1
	func state() -> String:
		return "unavailable"
	func is_ready() -> bool:
		return false
	func search(_f: Dictionary) -> Dictionary:
		return {"names": PackedStringArray(), "total": 0}


func test_apertura_avvia_catalogo_locale() -> void:
	var lc := EnsureLocal.new()
	add_child_autofree(lc)
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.shell = shell
	e.search = search
	e.legality = legality
	e.local = lc
	add_child_autofree(e)
	await e.open("d1", {})
	await wait_process_frames(2)
	assert_eq(lc.ensures, 1, "il deck editor apre il catalogo locale")
	assert_eq(e.search_panel().local, lc)
