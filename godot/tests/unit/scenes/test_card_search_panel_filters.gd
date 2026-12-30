extends GutTest
## Filtri del catalogo locale nel pannello di ricerca del deck editor (tappa 2): tipo, costo,
## testo, casella del formato, ripiego sulla ricerca dal server quando il catalogo non è pronto.

const DIR := "user://test_panel_catalog"
const BULK := "res://tests/fixtures/scryfall/oracle_cards_sample.json"


## Come l'autoload `LocalCatalog`, con lo stato deciso dal test; la ricerca è quella vera del core.
class FakeLocal extends Node:
	signal state_changed(state: String)
	var st := "ready"
	var canned: Variant = null
	func state() -> String:
		return st
	func is_ready() -> bool:
		return st == "ready"
	func set_state(s: String) -> void:
		st = s
		state_changed.emit(s)
	func search(filters: Dictionary) -> Dictionary:
		if canned != null:
			return canned
		return LocalCatalogCore.search(filters)


class FakeCatalog extends Node:
	signal texture_ready(card_name: String, size: String)
	signal info_ready(card_name: String)
	var requested: Array = []
	func request(names: Array) -> void:
		requested.append_array(names)
	func info(_n: String) -> Dictionary:
		return {}
	func is_pending(_n: String) -> bool:
		return false
	func texture(_n: String, _size: String = "normal") -> Texture2D:
		return null


var local: FakeLocal
var search: CardSearch
var draft: DeckDraft
var panel: CardSearchPanel


func before_all() -> void:
	LocalCatalogCore.reset()
	DirAccess.make_dir_recursive_absolute(DIR)
	LocalCatalogCore.convert_bulk(ProjectSettings.globalize_path(BULK), ProjectSettings.globalize_path(DIR + "/cards.json.gz"))
	await LocalCatalogCore.start_open(ProjectSettings.globalize_path(DIR), false)


func after_all() -> void:
	LocalCatalogCore.reset()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR + "/cards.json.gz"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))


func _make(state: String = "ready", format_id: String = "casual", bucket: String = "constructed") -> void:
	local = FakeLocal.new()
	local.st = state
	add_child_autofree(local)
	search = CardSearch.new()
	search.local = local
	add_child_autofree(search)
	var d := Deck.new()
	d.format = bucket
	d.format_id = format_id
	draft = DeckDraft.new(d)
	panel = CardSearchPanel.new()
	panel.search = search
	panel.catalog = FakeCatalog.new()
	add_child_autofree(panel.catalog)
	panel.local = local
	panel.draft = draft
	add_child_autofree(panel)


func _settle() -> void:
	await wait_seconds(CardSearch.LOCAL_DELAY + 0.1)


func test_controlli_disabilitati_senza_catalogo() -> void:
	_make("unavailable", "Modern")
	assert_false(panel.filters_enabled())
	assert_true(panel.kind_button().disabled)
	assert_true(panel.cost_button(2).disabled)
	assert_false(panel.text_field().editable)
	assert_false(panel.format_box().visible)
	assert_eq(panel.note_text(), tr("Card catalog unavailable: searching card names on the server."))
	local.set_state("loading")
	assert_eq(panel.note_text(), tr("The card catalog is downloading: type, cost and text filters will be available shortly."))


func test_filtri_senza_nome() -> void:
	_make()
	assert_true(panel.filters_enabled())
	panel.set_kind("land")
	await _settle()
	assert_eq(panel.shown_names(), ["Forest"])


func test_costo_7_piu() -> void:
	_make()
	assert_eq(panel.cost_button(7).text, "7+")
	panel.set_cost(7, true)
	await _settle()
	assert_eq(panel.shown_names(), ["Emrakul, the Aeons Torn"])


func test_testo() -> void:
	_make()
	panel.set_text("flying")
	await _settle()
	assert_eq(panel.shown_names(), ["Delver of Secrets", "Emrakul, the Aeons Torn", "Ornithopter"])


func test_colori_in_locale() -> void:
	_make()
	panel.set_color("G", true)
	await _settle()
	assert_eq(panel.shown_names(), ["Llanowar Elves"])


func test_casella_formato() -> void:
	_make("ready", "Modern")
	assert_true(panel.format_box().visible)
	assert_eq(panel.format_box().text, tr("Only cards legal in %s") % "Modern")
	assert_true(panel.format_box().button_pressed)
	assert_eq(panel.filters()["format"], "modern")
	panel.set_format_limit(false)
	assert_eq(panel.filters()["format"], "")
	panel.set_format_limit(true)
	draft.set_format("constructed", "casual")
	assert_false(panel.format_box().visible)
	assert_eq(panel.filters()["format"], "")


func test_cambio_formato_ripete() -> void:
	_make("ready", "Legacy")
	panel.set_cost(0, true)
	await _settle()
	assert_false(panel.shown_names().has("Black Lotus"))
	draft.set_format("constructed", "Vintage")
	await _settle()
	assert_eq(panel.format_box().text, tr("Only cards legal in %s") % "Vintage")
	assert_true(panel.shown_names().has("Black Lotus"))


func test_pronto_dopo() -> void:
	_make("loading")
	panel.set_query("bolt")
	assert_false(panel.filters_enabled())
	local.set_state("ready")
	assert_true(panel.filters_enabled())
	await _settle()
	assert_eq(panel.shown_names(), ["Lightning Bolt"])


func test_limite_200_nota() -> void:
	_make()
	var names := PackedStringArray()
	for i in 200:
		names.append("Card %03d" % i)
	local.canned = {"names": names, "total": 250}
	panel.set_kind("creature")
	await _settle()
	assert_eq(panel.shown_names().size(), 200)
	assert_eq(panel.note_text(), tr("Showing the first 200 of %d cards: narrow the filters.") % 250)


func test_aggiunta_e_copie_invariate() -> void:
	_make()
	panel.set_query("4 Lightning Bolt")
	await _settle()
	assert_eq(panel.shown_names(), ["Lightning Bolt"])
	watch_signals(panel)
	panel.add_card("Lightning Bolt")
	assert_signal_emitted_with_parameters(panel, "card_added", ["Lightning Bolt", "main"])
	assert_eq(draft.count("main"), 4)


func test_nessun_filtro_niente_ricerca() -> void:
	_make()
	panel.set_query("b")
	await _settle()
	assert_eq(panel.shown_names(), [])
	assert_eq(panel.note_text(), tr("Click a card to add it, or drag it onto a pile or the sideboard. Right-click a card in the deck to change its printing."))


func test_risposta_server_tardiva_ignorata() -> void:
	_make("loading")
	panel.set_query("bolt")
	local.set_state("ready")
	await _settle()
	assert_eq(panel.shown_names(), ["Lightning Bolt"])
	search.results.emit("bolt", ["Bolt Bend", "Lightning Bolt"])
	assert_eq(panel.shown_names(), ["Lightning Bolt"], "in locale le risposte del server si ignorano")
