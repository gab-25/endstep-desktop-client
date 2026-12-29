extends GutTest
## Editor dei deck (Task 17): pile con − e +, trascinamento tra main e sideboard, intestazione,
## salvataggio con ritardo come il sito (U6), "Not saved" con "Try again", flush all'uscita.
## `Decks` e `CardCatalog` finti, nessuna rete. Lista Elves del mockup b7c2.

const FIX := "res://tests/fixtures/decks/elves_mockup.json"


class FakeDecks extends Node:
	signal list_changed()
	signal deck_saved(id: String)
	signal save_failed(id: String, message: String)
	signal deck_deleted(id: String)
	var fix: Dictionary = {}
	var saves: Array[Deck] = []
	var fetches := 0
	var saving := false
	var last_error := ""
	func fetch(id: String) -> Deck:
		fetches += 1
		await get_tree().process_frame
		if id != "d1":
			last_error = "Couldn't open the deck"
			return null
		return Deck.from_dict(fix["deck"])
	func save(deck: Deck) -> void:
		saves.append(deck)
		saving = true
	func is_saving(_id: String) -> bool:
		return saving
	func is_dirty(_id: String) -> bool:
		return saving
	func finish(ok: bool) -> void:
		saving = false
		if ok:
			deck_saved.emit("d1")
		else:
			save_failed.emit("d1", "Couldn't save the deck: 500")


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	signal info_ready(card_name: String)
	var data: Dictionary = {}
	func info(n: String) -> Dictionary:
		return data.get(n, {})
	func request(_names: Array) -> void:
		pass
	func texture(_n: String, _size: String = "normal") -> Texture2D:
		return null
	func placeholder() -> Texture2D:
		return null


class FakePlay extends Control:
	var preselected: Array = []
	func preselect_deck(id: String) -> void:
		preselected.append(id)


class FakeShell extends Node:
	var shown: Array = []
	var toasts: Array = []
	var play := FakePlay.new()
	func show_screen(id: String) -> void:
		shown.append(id)
	func current_screen() -> Control:
		return play if shown.size() > 0 and shown[-1] == "play" else null
	func show_toast(text: String, _a: String = "", _c: Callable = Callable(), _s: float = 5.0) -> Variant:
		toasts.append(text)
		return null


var decks: FakeDecks
var catalog: FakeCatalog
var shell: FakeShell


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
	autofree(shell.play)


func _editor() -> DeckEditor:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.shell = shell
	e.save_delay = 0.05
	add_child_autofree(e)
	await e.open("d1")
	await wait_process_frames(2)
	return e


func test_plus_minus_buttons() -> void:
	var e: DeckEditor = await _editor()
	var col := e.piles().column_with("Llanowar Elves")
	assert_not_null(col)
	assert_false(col.plus_button().visible, "− e + solo al passaggio del mouse")
	col.hover_card("Llanowar Elves")
	assert_true(col.plus_button().visible)
	assert_true(col.minus_button().visible)
	assert_eq(col.plus_button().tooltip_text, tr("One more"))
	assert_eq(col.minus_button().tooltip_text, tr("One fewer"))
	col.plus_button().pressed.emit()
	assert_eq(e.draft().copies("Llanowar Elves", "main"), 4)
	assert_eq(e.count_text(), tr("%d cards + %d sideboard") % [61, 15])
	assert_true(col.plus_button().visible, "dopo + la carta resta sotto il mouse")
	for i in 4:
		col.minus_button().pressed.emit()
	assert_eq(e.draft().copies("Llanowar Elves", "main"), 0)
	assert_null(e.piles().column_with("Llanowar Elves"), "a zero copie esce dalle pile")
	# Nella sideboard come nelle pile.
	var strip := e.sideboard()
	strip.hover_row("Lignify")
	strip.plus_button().pressed.emit()
	assert_eq(e.draft().copies("Lignify", "sideboard"), 2)
	assert_eq(strip.title_text(), tr("Sideboard · %d") % 16)
	await wait_process_frames(2) # le pile rifatte si liberano


func test_drag_to_sideboard_moves() -> void:
	var e: DeckEditor = await _editor()
	var col := e.piles().column_with("Quirion Ranger")
	var data: Dictionary = col.drag_data("Quirion Ranger")
	var strip := e.sideboard()
	assert_true(strip._can_drop_data(Vector2.ZERO, data))
	strip._drop_data(Vector2.ZERO, data)
	assert_eq(e.draft().copies("Quirion Ranger", "main"), 3)
	assert_eq(e.draft().copies("Quirion Ranger", "sideboard"), 1)
	# Nei raggruppamenti automatici un'altra colonna del main non cambia nulla.
	var lands := e.piles().column_with("Forest")
	var d2: Dictionary = e.piles().column_with("Elvish Mystic").drag_data("Elvish Mystic")
	assert_true(lands._can_drop_data(Vector2.ZERO, d2), "si può lasciare, ma resta com'è")
	lands._drop_data(Vector2.ZERO, d2)
	assert_eq(e.draft().copies("Elvish Mystic", "main"), 2)
	assert_eq(e.draft().count("main"), 59)
	# Dalla sideboard alle pile: torna nel main.
	var back: Dictionary = strip.drag_data("Faerie Macabre")
	assert_false(strip._can_drop_data(Vector2.ZERO, back), "sulla sideboard stessa no")
	lands._drop_data(Vector2.ZERO, back)
	assert_eq(e.draft().copies("Faerie Macabre", "main"), 1)
	assert_eq(e.draft().copies("Faerie Macabre", "sideboard"), 3)
	assert_eq(e.count_text(), tr("%d cards + %d sideboard") % [60, 15])
	await wait_process_frames(2)


func test_header_count_text() -> void:
	var e: DeckEditor = await _editor()
	assert_eq(e.count_text(), tr("%d cards + %d sideboard") % [60, 15])
	assert_eq(e.name_field().text, "Elves")
	assert_eq(e.format_text(), "Pauper")
	assert_eq(e.play_button().text, tr("Play with this deck").to_upper())
	# Il deck della lista Elves: curva e conteggi della colonna di destra.
	assert_eq(e.stats().curve_values(), {"0": 0, "1": 16, "2": 16, "3": 8, "4": 0, "5+": 10})
	assert_eq(e.stats().type_values(), {"Creatures": 40, "Spells": 10, "Lands": 10})
	# Nome: si cambia dal campo e si salva come il resto.
	e.name_field().text = "Elves v2"
	e.name_field().text_submitted.emit("Elves v2")
	assert_eq(e.draft().to_deck().name, "Elves v2")
	# "Play with this deck": Gioca con il deck preselezionato, dopo il salvataggio.
	e.play_button().pressed.emit()
	assert_eq(decks.saves.size(), 1, "prima si salva")
	assert_eq(shell.shown, ["play"])
	assert_eq(shell.play.preselected, ["d1"])


func test_save_status_and_retry() -> void:
	var e: DeckEditor = await _editor()
	assert_eq(e.status_text(), tr("Saved"))
	assert_false(e.try_again_button().visible)
	var col := e.piles().column_with("Forest")
	col.hover_card("Forest")
	col.plus_button().pressed.emit()
	col.plus_button().pressed.emit()
	assert_eq(e.status_text(), tr("Saving…"), "subito, durante il ritardo")
	assert_eq(decks.saves.size(), 0, "il PUT aspetta 500 ms senza modifiche")
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1, "un solo salvataggio per le due modifiche")
	assert_eq(decks.saves[0].count("main"), 62)
	assert_eq(e.status_text(), tr("Saving…"))
	decks.finish(true)
	assert_eq(e.status_text(), tr("Saved"))
	# Errore: "Not saved" con "Try again", la vista torna all'ultima versione del server.
	col = e.piles().column_with("Forest")
	col.hover_card("Forest")
	col.plus_button().pressed.emit()
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 2)
	decks.finish(false)
	assert_eq(e.status_text(), tr("Not saved"))
	assert_true(e.try_again_button().visible)
	assert_eq(e.try_again_button().text, tr("Try again"))
	assert_eq(e.status_tooltip(), "Couldn't save the deck: 500")
	assert_eq(e.draft().count("main"), 62, "la versione del server")
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 2, "nessun nuovo invio da solo")
	e.try_again_button().pressed.emit()
	assert_eq(decks.saves.size(), 3, "Try again rimanda la modifica")
	assert_eq(decks.saves[2].count("main"), 63)
	assert_eq(e.draft().count("main"), 63)
	assert_eq(e.status_text(), tr("Saving…"))
	decks.finish(true)
	assert_eq(e.status_text(), tr("Saved"))


func test_before_leave_saves_dirty() -> void:
	var e: DeckEditor = await _editor()
	e.before_leave()
	assert_eq(decks.saves.size(), 0, "niente da salvare")
	e.sideboard()._drop_data(Vector2.ZERO, e.piles().column_with("Forest").drag_data("Forest"))
	e.before_leave()
	assert_eq(decks.saves.size(), 1, "flush subito, senza aspettare il ritardo")
	assert_eq(decks.saves[0].count("sideboard"), 16)
	e.before_leave()
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1, "idempotente: la Shell può chiamarla due volte")
	# Il deck eliminato altrove: l'editor torna a Decks, senza salvare.
	e.piles().column_with("Forest").hover_card("Forest")
	e.piles().column_with("Forest").plus_button().pressed.emit()
	decks.deck_deleted.emit("d1")
	assert_eq(shell.shown, ["decks"])
	e.before_leave()
	await wait_seconds(0.12)
	assert_eq(decks.saves.size(), 1, "un deck eliminato non si salva")


func test_open_failure_shows_message() -> void:
	var e := DeckEditor.new()
	e.decks = decks
	e.catalog = catalog
	e.shell = shell
	add_child_autofree(e)
	await e.open("nope")
	assert_eq(e.error_text(), "Couldn't open the deck")
	e.before_leave()
	assert_eq(decks.saves.size(), 0)
