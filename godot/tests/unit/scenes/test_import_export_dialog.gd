extends GutTest
## Dialogo "Import / Export" (Task 18): un testo sporco mostra le righe non lette e i nomi non
## trovati prima di applicare e chiede conferma (Review Focus 3); dall'elenco l'import crea un deck
## nuovo (un solo `POST`, nessuna ripetizione); l'export copia e salva in Download.

const DeckFakes := preload("res://tests/helpers/deck_fakes.gd")
const DOWNLOADS := "user://test_export_downloads"
const DIRTY := "Creatures (8)\n4 Llanowar Elfs\n4\n0 Island\n20 Forest\n\nSideboard\n2 Pyroblast\n"


class FakeDecks extends Node:
	signal list_changed()
	signal deck_deleted(id: String)
	signal delete_failed(id: String, message: String)
	const UNDO_TOAST_SECS := 8.0
	var decks: Array[Deck] = []
	var folders: Array[Dictionary] = []
	var created: Array[Deck] = []
	var fail_create := false
	var last_error := ""
	var full: Dictionary = {}
	func list_age() -> float:
		return 0.0
	func load_list() -> bool:
		return true
	func create(deck: Deck) -> String:
		created.append(DeckDraft.copy_deck(deck))
		await get_tree().process_frame
		if fail_create:
			last_error = "Couldn't create the deck: 500"
			return ""
		deck.id = "new1"
		return "new1"
	func fetch(id: String) -> Deck:
		await get_tree().process_frame
		return full.get(id)


class FakeShell extends Node:
	var opened: Array = []
	var toasts: Array = []
	func open_deck(id: String, back: Dictionary = {}) -> void:
		opened.append([id, back])
	func show_toast(text: String, _a: String = "", _c: Callable = Callable(), _s: float = 5.0) -> Variant:
		toasts.append(text)
		return null


var importer: DeckFakes.FakeImporter
var got: Array = []


func before_each() -> void:
	importer = DeckFakes.FakeImporter.new()
	got = []
	_rm_downloads()


func after_each() -> void:
	_rm_downloads()


func _rm_downloads() -> void:
	var d := DirAccess.open(DOWNLOADS)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(DOWNLOADS)


func _dialog() -> ImportExportDialog:
	var dlg := ImportExportDialog.new()
	dlg.importer = importer
	add_child_autofree(dlg)
	dlg.import_ready.connect(func(p: Dictionary) -> void: got.append(p))
	return dlg


func _deck() -> Deck:
	var fix: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/decks/elves_mockup.json"))
	return Deck.from_dict(fix["deck"])


func test_import_shows_errors_and_needs_confirmation() -> void:
	importer.unknown = ["Llanowar Elfs"]
	importer.unchecked_names = ["Pyroblast"]
	var dlg := _dialog()
	dlg.open_import()
	assert_true(dlg.visible)
	assert_eq(dlg.heading(), tr("Import a deck"))
	assert_true(dlg.import_button().disabled, "senza testo non si importa")
	dlg.list_field().text = DIRTY
	dlg.list_field().text_changed.emit()
	assert_false(dlg.import_button().disabled)
	await dlg.press_import()
	assert_eq(got, [], "niente si applica prima della conferma")
	assert_true(dlg.is_reviewing())
	assert_eq(importer.asked, [["Llanowar Elfs", "Forest", "Pyroblast"]], "i nomi si controllano prima")
	var t := dlg.review_text()
	assert_string_contains(t, tr("%d cards read.") % 26)
	assert_string_contains(t, tr("%d lines were not read:") % 2)
	assert_string_contains(t, "• 4  " + tr("line %d") % 3)
	assert_string_contains(t, "• 0 Island  " + tr("line %d") % 4)
	assert_string_contains(t, tr("1 name was not found:"))
	assert_string_contains(t, "• Llanowar Elfs")
	assert_string_contains(t, tr("Some card names could not be checked."))
	assert_string_contains(t, "• Pyroblast")
	assert_false("Creatures" in t, "le intestazioni di altri siti non sono errori")
	assert_eq(dlg.import_button().text, tr("Import anyway"))
	await dlg.press_import()
	assert_eq(got.size(), 1)
	var p: Dictionary = got[0]
	assert_eq(p["main"].map(func(c: DeckCard) -> String: return "%d %s" % [c.count, c.name]),
		["4 Llanowar Elfs", "20 Forest"], "i nomi non trovati entrano com'erano")
	assert_eq(p["sideboard"].map(func(c: DeckCard) -> String: return c.name), ["Pyroblast"])
	# Un testo pulito dall'elenco si applica subito.
	got.clear()
	importer.unknown = []
	importer.unchecked_names = []
	var clean := _dialog()
	clean.open_import()
	clean.list_field().text = "4 Lightning Bolt\n20 Mountain"
	await clean.press_import()
	assert_false(clean.is_reviewing())
	assert_eq(got.size(), 1)
	# Niente di leggibile: il testo del sito, niente da applicare.
	got.clear()
	var none := _dialog()
	none.open_import()
	none.list_field().text = "hello"
	none.list_field().text = "4\n0 x"
	await none.press_import()
	assert_eq(got, [])
	assert_eq(none.error_text(), tr(DeckText.NOTHING_READ))


## Nell'editor, sopra un deck con carte: "Replace the deck?" anche con un testo pulito.
func test_import_in_editor_asks_to_replace() -> void:
	var dlg := _dialog()
	dlg.open_editor(_deck())
	assert_eq(dlg.sub_text(), tr("It replaces this deck's list (it asks first)."))
	dlg.list_field().text = "4 Lightning Bolt\n20 Mountain"
	await dlg.press_import()
	assert_true(dlg.is_reviewing())
	assert_string_contains(dlg.review_text(), tr("Importing puts the %d imported cards in place of the %d cards in %s.") % [24, 75, "Elves"])
	assert_eq(dlg.import_button().text, tr("Replace the deck"))
	await dlg.press_import()
	assert_eq(got.size(), 1)


## Link non supportato: il testo del server e "Paste the list instead".
func test_import_link_error_offers_paste() -> void:
	importer.link_result = {"main": [], "sideboard": [], "commanders": [], "companion": "", "name": "",
		"errors": [], "error": "Auto-import isn't available for this link.", "code": "unsupported_site", "label": ""}
	var dlg := _dialog()
	dlg.open_import()
	dlg.set_source("link")
	dlg.link_field().text = "https://example.com/deck/1"
	await dlg.press_import()
	assert_eq(importer.links, ["https://example.com/deck/1"], "una richiesta sola")
	assert_eq(dlg.error_text(), "Auto-import isn't available for this link.")
	assert_eq(got, [])
	assert_eq(dlg.source, "link")


func test_import_from_list_creates_deck() -> void:
	var decks := FakeDecks.new()
	add_child_autofree(decks)
	var shell := FakeShell.new()
	add_child_autofree(shell)
	var s := DeckListScreen.new()
	s.decks = decks
	s.shell = shell
	add_child_autofree(s)
	await wait_process_frames(2)
	s.io_dialog().importer = importer
	importer.unknown = []
	s._on_import()
	var dlg := s.io_dialog()
	assert_true(dlg.visible)
	assert_false(dlg._tab_row.visible, "dall'elenco solo l'import")
	dlg.list_field().text = "About\nName Burn\n\n4 Lightning Bolt\n20 Mountain\n\nSideboard\n2 Pyroblast"
	await dlg.press_import()
	await wait_process_frames(3)
	assert_eq(decks.created.size(), 1)
	var d: Deck = decks.created[0]
	assert_eq([d.name, d.format, d.count("main"), d.count("sideboard")], ["Burn", "constructed", 24, 2])
	assert_eq(shell.opened, [["new1", {}]], "poi l'editor del deck nuovo")
	assert_false(dlg.visible)
	# Un errore resta nel dialogo; nessuna ripetizione automatica.
	decks.fail_create = true
	s._on_import()
	dlg.list_field().text = "4 Lightning Bolt"
	await dlg.press_import()
	await wait_process_frames(3)
	assert_eq(decks.created.size(), 2)
	assert_true(dlg.visible)
	assert_eq(dlg.error_text(), "Couldn't create the deck: 500")
	await wait_seconds(0.2)
	assert_eq(decks.created.size(), 2, "non si ripete da solo")
	assert_eq(shell.opened.size(), 1)


func test_export_copy_and_save() -> void:
	var copied: Array = []
	var dlg := _dialog()
	dlg.copy_fn = func(t: String) -> void: copied.append(t)
	DirAccess.make_dir_recursive_absolute(DOWNLOADS)
	dlg.download_dir = ProjectSettings.globalize_path(DOWNLOADS)
	var deck := _deck()
	dlg.open_export(deck)
	assert_eq(dlg.heading(), tr("Export %s") % "Elves")
	assert_eq(dlg.export_text(), DeckText.export(deck, "text"))
	dlg.set_kind("mtgo")
	assert_eq(dlg.export_text(), DeckText.export(deck, "mtgo"))
	assert_false("folds" in dlg.hint_text(), "l'avviso MTGO del sito qui non vale")
	dlg.set_kind("mtga")
	assert_eq(dlg.export_text(), DeckText.export(deck, "mtga"))
	dlg.copy_button().pressed.emit()
	assert_eq(copied, [DeckText.export(deck, "mtga")])
	assert_eq(dlg.status_text(), tr("Copied."))
	var path := dlg.save_to_downloads()
	assert_eq(path.get_file(), "elves.txt")
	assert_eq(FileAccess.get_file_as_string(path), DeckText.export(deck, "mtga"))
	assert_eq(dlg.status_text(), tr("Saved to Downloads as %s.") % "elves.txt")
	var again := dlg.save_to_downloads()
	assert_eq(again.get_file(), "elves-2.txt", "non sovrascrive")
	assert_eq(ImportExportDialog.file_stem("Mono-Red Burn!"), "mono-red_burn")
	assert_eq(ImportExportDialog.file_stem("???"), "deck")
	# Senza cartella Download: il motivo, nessun file.
	dlg.download_dir = ProjectSettings.globalize_path(DOWNLOADS).path_join("missing")
	assert_eq(dlg.save_to_downloads(), "")
	assert_eq(dlg.status_text(), tr("Downloads folder not found"))


## Review 1: "Cancel" durante "Reading…" scarta la lettura: niente `import_ready`, niente `create`.
func test_cancel_while_reading_applies_nothing() -> void:
	importer.hold = true
	var dlg := _dialog()
	dlg.open_import()
	dlg.list_field().text = "4 Lightning Bolt\n20 Mountain"
	dlg.press_import()
	await wait_process_frames(2)
	assert_eq(dlg.import_button().text, tr("Reading…"))
	dlg._cancel.pressed.emit()
	assert_false(dlg.visible)
	importer.hold = false
	await wait_process_frames(4)
	assert_eq(got, [], "chiuso durante la lettura: non si applica")
	# Dall'elenco: nessun deck creato.
	var decks := FakeDecks.new()
	add_child_autofree(decks)
	var shell := FakeShell.new()
	add_child_autofree(shell)
	var s := DeckListScreen.new()
	s.decks = decks
	s.shell = shell
	add_child_autofree(s)
	await wait_process_frames(2)
	s.io_dialog().importer = importer
	importer.hold = true
	s._on_import()
	s.io_dialog().list_field().text = "4 Lightning Bolt"
	s.io_dialog().press_import()
	await wait_process_frames(2)
	s.io_dialog().hide()
	importer.hold = false
	await wait_process_frames(4)
	assert_eq(decks.created.size(), 0)
	assert_eq(shell.opened, [])
	# Riaperto, si importa di nuovo da capo.
	s._on_import()
	assert_eq(s.io_dialog().import_button().text, tr("Import"))


class LinkCatalog extends Node:
	var data := {"Lightning Bolt": {"name": "Lightning Bolt"}, "Mountain": {"name": "Mountain"}}
	var requested: Array = []
	func request(names: Array) -> void:
		requested.append(names.duplicate())
	func is_pending(_n: String) -> bool:
		return false
	func info(n: String) -> Dictionary:
		return data.get(n, {})
	func is_absent(n: String) -> bool:
		return not data.has(n)


## Review 1: import da un link riuscito con `DeckImport` vero: un solo `POST`, poi il controllo dei
## nomi, poi l'applicazione (con il nome del sito e la sorgente per il toast).
func test_import_link_success() -> void:
	var server := FakeHttpServer.new()
	add_child_autofree(server)
	server.start()
	var client := ApiClient.new()
	add_child_autofree(client)
	client.base_url = server.url()
	server.set_route("/api/decks/import-link", 200, JSON.stringify({"text": "4 Lightning Bolt\n20 Mountain\n2 Lightnig Bolt",
		"label": "Moxfield", "name": "Burn"}), ["Content-Type: application/json"])
	var cat := LinkCatalog.new()
	add_child_autofree(cat)
	var real := DeckImport.new()
	real.api = client
	real.catalog = cat
	var dlg := ImportExportDialog.new()
	dlg.importer = real
	add_child_autofree(dlg)
	dlg.import_ready.connect(func(p: Dictionary) -> void: got.append(p))
	dlg.open_import()
	dlg.set_source("link")
	dlg.link_field().text = "https://moxfield.com/decks/abc"
	await dlg.press_import()
	var posts := server.requests.filter(func(r: Dictionary) -> bool: return r["path"] == "/api/decks/import-link")
	assert_eq(posts.size(), 1, "un solo POST")
	assert_eq(JSON.parse_string(posts[0]["body"]), {"url": "https://moxfield.com/decks/abc"})
	assert_eq(cat.requested, [["Lightning Bolt", "Mountain", "Lightnig Bolt"]], "poi i nomi")
	assert_true(dlg.is_reviewing(), "un nome non trovato chiede conferma")
	assert_string_contains(dlg.review_text(), "• Lightnig Bolt")
	assert_eq(got, [])
	await dlg.press_import()
	assert_eq(got.size(), 1)
	assert_eq([got[0]["name"], got[0]["source_label"]], ["Burn", "Moxfield"])
	assert_eq(server.requests.size(), 1, "nessuna altra richiesta")
