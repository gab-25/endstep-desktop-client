class_name DeckEditor
extends Control
## Editor dei deck (Task 17). In alto l'intestazione con la copertina,
## il nome modificabile ("Deck name"), il formato, "60 cards + 15 sideboard" e lo stato del
## salvataggio ("Saved", "Saving…", "Not saved" con "Try again"), poi "Import / Export" e
## "PLAY WITH THIS DECK". Al centro le pile (`DeckPiles`), a destra la curva e i tipi
## (`DeckStats`) con la sideboard in fondo (`SideboardStrip`). A sinistra c'è il posto della
## ricerca (`search_slot`, Task 18), nascosto finché è vuoto.
##
## Salvataggio come il sito (U6): ogni modifica cambia subito la vista e, dopo `save_delay`
## (500 ms) senza altre modifiche, parte `Decks.save` con il deck intero (il servizio manda solo i
## campi cambiati, uno alla volta, sempre l'ultima versione). `before_leave()` lo manda subito ed è
## idempotente: la Shell può chiamarla più volte. Un errore non si ripete da solo: la vista torna
## all'ultima versione del server e lo stato dice "Not saved" con "Try again", che riapplica le
## modifiche e le rimanda. Se il deck viene eliminato (`Decks.deck_deleted`) l'editor torna a
## Decks senza salvare.
##
## Task 18: a sinistra la ricerca (`CardSearchPanel`); nell'intestazione il formato ("Set format",
## `FormatPicker` con il catalogo del server), la legalità dal vivo (`DeckLegality`: "Checking…",
## "✓ Legal in X", "! Not legal · N issues" che apre "What is not legal") e la copertina (un clic:
## la griglia d'arte di `PrintingPicker`). Tasto destro su una carta: il menu del sito ("One
## more", "Move 1 to the sideboard", "Make commander", "Make companion", "Use as cover art",
## "Change printing…"…). "Import / Export" apre `ImportExportDialog`. `return_to`
## `{kind: "table", id, issues}` (da "Fix it in the editor") mostra "Back to the table" e apre
## l'elenco dei problemi.

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const GREEN := Color("#7ee06a")
const LINE := Color(1, 1, 1, 0.09)
const SAVE_DELAY := 0.5
const NAME_MAX := 200

## Iniettabili (test, strumenti); se null, gli autoload. `shell` ha `show_screen`,
## `current_screen` e `show_toast`.
var decks: Node = null
var catalog: Node = null
var settings: Node = null
var shell: Node = null
var save_delay := SAVE_DELAY
## Iniettabili (test): ricerca delle carte (`CardSearch`) e legalità (`DeckLegality`); se null,
## l'editor crea i suoi.
var search: Node = null
var legality: Node = null
## Iniettabile (test): catalogo carte locale; se null l'autoload `LocalCatalog`.
var local: Node = null

var deck_id := ""
var return_to: Dictionary = {}

var _draft: DeckDraft = null
## Ultima versione nota del server (aperta o salvata).
var _server: Deck = null
## Ultimo deck passato a `Decks.save`.
var _sent: Deck = null
var _awaiting := false
var _failed := false
var _failed_message := ""
## La bozza al momento dell'errore: "Try again" la riapplica.
var _failed_draft: Deck = null
var _closed := false
var _open_gen := 0
var _shown_gen := -1
## Ultimo "Try again" rimandato da `Decks.retry_save` (editor riaperto dopo un errore): a
## salvataggio riuscito la vista prende la versione del server.
var _remote_retry := false
var _render_queued := false
## Stampe per nome lette per mostrare la stampa scelta nelle pile, nomi già chiesti e `scryfallId`
## delle stampe mostrate (per `texture_ready`).
var _printing_art: Dictionary = {}
var _printing_asked: Dictionary = {}
var _printing_ids: Dictionary = {}

var _timer: Timer
var _cover: TextureRect
var _bg_art: TextureRect
var _name: LineEdit
var _format: Button
var _legal: Button
var _count: Label
var _status: Label
var _try_again: Button
var _import: Button
var _play: Button
var _search_slot: PanelContainer
var _piles: DeckPiles
var _stats: DeckStats
var _side: SideboardStrip
var _message: Label
var _body: Control
var _back: Button
var _issues_box: PanelContainer
var _issues_list: VBoxContainer
var _search_panel: CardSearchPanel
var _card_menu: PopupMenu
var _menu_actions: Dictionary = {}
var _format_picker: FormatPicker
var _art: PrintingPicker
var _io: ImportExportDialog
## Modalità cube (fase 4): `decks` è il servizio `Cubes`; niente formato, legalità, sideboard,
## copertina, stampe né "Play with this deck".
var is_cube := false
const CUBE_NAME_MAX := 80
var _cube_link: LinkButton
var _cover_frame: Control
var _io_menu: PopupMenu
## Ultimo verdetto di `DeckLegality` e se se ne aspetta uno nuovo.
var _verdict: Dictionary = {}
var _checking := false
var _issues_open := false
## Ultimo menu della carta aperto [nome, zona, punto]: si rifà se arriva il catalogo dei formati.
var _menu_args: Array = []


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_flush)
	add_child(_timer)


func _ready() -> void:
	decks = _autoload(decks, "Decks")
	catalog = _autoload(catalog, "CardCatalog")
	settings = _autoload(settings, "Settings")
	_build()
	if decks != null:
		for pair in [["deck_saved", _on_saved], ["save_failed", _on_save_failed], ["deck_deleted", _on_deleted],
				["put_saved", _on_put_saved], ["closing", _on_app_closing]]:
			if decks.has_signal(pair[0]):
				decks.connect(pair[0], pair[1])
	if catalog != null:
		if catalog.has_signal("texture_ready"):
			catalog.texture_ready.connect(_on_texture_ready)
		if catalog.has_signal("info_ready"):
			catalog.info_ready.connect(_on_info_ready)
	if search == null:
		search = CardSearch.new()
	if search.get_parent() == null:
		add_child(search)
	if legality == null:
		legality = DeckLegality.new()
	if legality.get_parent() == null:
		add_child(legality)
	if legality.has_signal("verdict"):
		legality.verdict.connect(_on_verdict)
	if decks != null and decks.has_signal("formats_changed"):
		decks.formats_changed.connect(_on_formats_changed)
	local = _autoload(local, "LocalCatalog")
	_build_search()
	_build_dialogs()
	# Carica il catalogo locale (e la prima volta lo scarica) per i filtri della ricerca.
	if local != null and local.has_method("ensure"):
		local.ensure()
	_toasts()
	_render()


func _autoload(v: Node, n: String) -> Node:
	if v != null:
		return v
	return get_node_or_null("/root/" + n)


## Apre il deck `id` (`Decks.fetch`). `back` è la destinazione del ritorno (Task 18). Si può
## aspettare: finisce quando il deck è mostrato (o l'errore). L'attesa della rete non vive
## nell'editor (`_fetch_then`, statica): se l'editor si libera prima della risposta, la risposta
## si scarta senza riprendere una funzione su un'istanza che non c'è più.
func open(id: String, back: Dictionary = {}) -> void:
	deck_id = id
	return_to = back
	_issues_open = back.get("issues") == true
	if not is_node_ready():
		await ready
	_open_gen += 1
	var gen := _open_gen
	_set_message(tr("Loading…"))
	if decks == null:
		_on_fetched(null, id, gen)
		return
	var w := Waiter.new()
	_fetch_then(decks, id, _on_fetched.bind(id, gen), w)
	if _shown_gen != gen:
		await w.done


## Fine di `_fetch_then`: chi aspetta `open` riprende su questo oggetto, non sull'editor.
class Waiter extends RefCounted:
	signal done()


## `Decks.fetch` fuori dall'istanza: `done` (un Callable sull'editor) si chiama, e `w.done` si
## emette, solo se l'editor c'è ancora.
static func _fetch_then(dk: Node, id: String, done: Callable, w: Waiter) -> void:
	var d: Deck = await dk.fetch(id)
	if done.is_valid():
		done.call(d)
		w.done.emit()


func _on_fetched(d: Deck, id: String, gen: int) -> void:
	if gen != _open_gen or deck_id != id:
		return
	_shown_gen = gen
	if d == null:
		var err: String = str(decks.get("last_error")) if decks != null else ""
		_set_message(err if err != "" else tr("Couldn't open the deck"))
		return
	_server = d
	_draft = DeckDraft.new(d, _card_info)
	_draft.changed.connect(_on_draft_changed)
	_piles.draft = _draft
	_side.draft = _draft
	if _search_panel != null:
		_search_panel.draft = _draft
	# Un salvataggio di questo deck fallito prima (per esempio dopo l'uscita dall'editor): la
	# vista è quella del server, con "Not saved" e "Try again" (che rimanda la versione rimasta
	# in `Decks`).
	if decks != null and decks.has_method("has_failed") and decks.has_failed(id):
		_failed = true
		_failed_draft = null
		_failed_message = str(decks.failed_message(id)) if decks.has_method("failed_message") else ""
	if catalog != null and catalog.has_method("request"):
		var names: Array = []
		for c in d.main + d.sideboard:
			names.append(c.name)
		names.append_array(d.commanders)
		catalog.request(names)
	_set_message("")
	_render(true)
	if is_cube:
		return
	_check_legality()
	# Il catalogo dei formati, come `Ue=de()` del sito all'apertura (cache di 5 minuti in
	# `Decks`): nomi dei formati del server e compagno ("Make companion").
	if decks != null and decks.has_method("format_catalog"):
		decks.format_catalog()


func draft() -> DeckDraft:
	return _draft


## Salva subito le modifiche in sospeso (la Shell la chiama prima di lasciare la schermata, a volte
## due volte: la seconda non fa nulla).
func before_leave() -> void:
	if _piles != null:
		_piles.close_popups()
	for w in [_card_menu, _format_picker, _art, _io]:
		if w != null and w.visible:
			w.hide()
	# Un nome scritto ma non ancora confermato fa parte delle modifiche da salvare.
	if _name != null and _name.has_focus():
		_commit_name(_name.text)
	_flush()


# --- costruzione --------------------------------------------------------------------------------

func _build() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	margin.add_child(col)
	col.add_child(_build_header())
	_issues_box = PanelContainer.new()
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color(RED, 0.08)
	isb.border_color = Color(RED, 0.45)
	isb.set_border_width_all(1)
	isb.set_corner_radius_all(10)
	isb.content_margin_left = 14
	isb.content_margin_right = 14
	isb.content_margin_top = 8
	isb.content_margin_bottom = 8
	_issues_box.add_theme_stylebox_override("panel", isb)
	_issues_box.tooltip_text = tr("What is not legal")
	_issues_box.visible = false
	col.add_child(_issues_box)
	var iscroll := ScrollContainer.new()
	iscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	iscroll.custom_minimum_size = Vector2(0, 0)
	_issues_box.add_child(iscroll)
	_issues_list = VBoxContainer.new()
	_issues_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_issues_list.add_theme_constant_override("separation", 2)
	iscroll.add_child(_issues_list)

	_message = Label.new()
	_message.add_theme_font_size_override("font_size", 15)
	_message.add_theme_color_override("font_color", DIM)
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.visible = false
	col.add_child(_message)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 16)
	col.add_child(body)
	_body = body
	_search_slot = PanelContainer.new()
	var ssb := PlayScreen.panel_style()
	for side in ["left", "right", "top", "bottom"]:
		ssb.set("content_margin_" + side, 12)
	_search_slot.add_theme_stylebox_override("panel", ssb)
	_search_slot.custom_minimum_size = Vector2(230, 0)
	_search_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_slot.size_flags_stretch_ratio = 0.22
	_search_slot.visible = false
	body.add_child(_search_slot)
	_piles = DeckPiles.new()
	if is_cube:
		_piles.settings_key = "cube_editor"
		_piles.group_by = "color"
	_piles.card_menu.connect(open_card_menu)
	_piles.settings = settings
	_piles.texture_of = _pile_texture
	_piles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_piles.size_flags_stretch_ratio = 0.57
	body.add_child(_piles)
	var right := PanelContainer.new()
	var rsb := PlayScreen.panel_style()
	for side in ["left", "right", "top", "bottom"]:
		rsb.set("content_margin_" + side, 14)
	right.add_theme_stylebox_override("panel", rsb)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 0.21
	right.custom_minimum_size = Vector2(250, 0)
	body.add_child(right)
	var rcol := VBoxContainer.new()
	rcol.add_theme_constant_override("separation", 16)
	right.add_child(rcol)
	_stats = DeckStats.new()
	rcol.add_child(_stats)
	_side = SideboardStrip.new()
	_side.card_menu.connect(open_card_menu)
	_side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rcol.add_child(_side)


func _build_header() -> Control:
	var head := PanelContainer.new()
	head.clip_contents = true
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0a0806")
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	head.add_theme_stylebox_override("panel", sb)
	# Illustrazione della copertina sfumata verso sinistra.
	var art := Control.new()
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(art)
	_bg_art = TextureRect.new()
	_bg_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg_art.anchor_left = 0.35
	_bg_art.modulate.a = 0.75
	_bg_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.add_child(_bg_art)
	var fade := TextureRect.new()
	var g := Gradient.new()
	g.set_color(0, Color(0.039, 0.031, 0.024, 1.0))
	g.set_color(1, Color(0.039, 0.031, 0.024, 0.35))
	g.add_point(0.3, Color(0.039, 0.031, 0.024, 0.97))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 256
	gt.height = 4
	fade.texture = gt
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.add_child(fade)

	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 14)
	pad.add_theme_constant_override("margin_right", 16)
	pad.add_theme_constant_override("margin_top", 10)
	pad.add_theme_constant_override("margin_bottom", 10)
	head.add_child(pad)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	pad.add_child(row)
	var cover_frame := PanelContainer.new()
	var csb := StyleBoxFlat.new()
	csb.bg_color = Color("#2a2218")
	csb.border_color = GOLD
	csb.set_border_width_all(2)
	csb.set_corner_radius_all(8)
	cover_frame.add_theme_stylebox_override("panel", csb)
	cover_frame.custom_minimum_size = Vector2(56, 56)
	cover_frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cover_frame.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	_cover_frame = cover_frame
	cover_frame.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	cover_frame.tooltip_text = tr("Change cover art")
	cover_frame.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			open_cover_picker())
	row.add_child(cover_frame)
	_cover = TextureRect.new()
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cover.custom_minimum_size = Vector2(52, 52)
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cover_frame.add_child(_cover)

	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(titles)
	_name = LineEdit.new()
	_name.max_length = NAME_MAX
	_name.placeholder_text = tr("Untitled")
	_name.tooltip_text = tr("Deck name")
	_name.flat = true
	_name.expand_to_text_length = true
	_name.select_all_on_focus = true
	_name.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_name.add_theme_font_size_override("font_size", 24)
	_name.add_theme_color_override("font_color", INK)
	_name.add_theme_color_override("caret_color", GOLD2)
	for st in ["normal", "focus", "read_only"]:
		var nsb := StyleBoxFlat.new()
		nsb.bg_color = Color(0, 0, 0, 0.35 if st == "focus" else 0.0)
		nsb.border_color = Color(GOLD, 0.6) if st == "focus" else Color(0, 0, 0, 0)
		nsb.border_width_bottom = 1
		nsb.content_margin_left = 2
		nsb.content_margin_right = 6
		_name.add_theme_stylebox_override(st, nsb)
	_name.text_submitted.connect(func(t: String) -> void:
		_commit_name(t)
		_name.release_focus())
	_name.focus_exited.connect(func() -> void: _commit_name(_name.text))
	titles.add_child(_name)
	var meta := HBoxContainer.new()
	meta.add_theme_constant_override("separation", 8)
	titles.add_child(meta)
	_format = DeckDialog.flat_button("", 14, GOLD2)
	_format.add_theme_constant_override("h_separation", 0)
	_format.pressed.connect(open_format_picker)
	meta.add_child(_format)
	_legal = DeckDialog.flat_button("", 14, GREEN)
	_legal.visible = false
	_legal.pressed.connect(_on_legal_pressed)
	meta.add_child(_legal)
	meta.add_child(_label(14, DIM, 400, "·"))
	_count = _label(14, DIM, 500)
	meta.add_child(_count)
	_cube_link = LinkButton.new()
	_cube_link.add_theme_font_size_override("font_size", 14)
	_cube_link.add_theme_color_override("font_color", GOLD2)
	_cube_link.visible = false
	_cube_link.pressed.connect(func() -> void:
		OS.shell_open("https://cubecobra.com/cube/overview/%s" % _cube_link.text.uri_encode()))
	meta.add_child(_cube_link)
	meta.add_child(_label(14, DIM, 400, "·"))
	_status = _label(14, DIM, 600)
	_status.mouse_filter = Control.MOUSE_FILTER_PASS
	meta.add_child(_status)
	_try_again = Button.new()
	_try_again.text = tr("Try again")
	_try_again.flat = true
	_try_again.focus_mode = Control.FOCUS_NONE
	_try_again.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_try_again.add_theme_font_override("font", PlayScreen.inter(700))
	_try_again.add_theme_font_size_override("font_size", 14)
	_try_again.add_theme_color_override("font_color", GOLD2)
	_try_again.add_theme_color_override("font_hover_color", Color.WHITE)
	_try_again.add_theme_constant_override("h_separation", 0)
	var tsb := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "focus"]:
		_try_again.add_theme_stylebox_override(st, tsb)
	_try_again.pressed.connect(retry)
	_try_again.visible = false
	meta.add_child(_try_again)

	_back = PlayScreen.ghost_button("← " + tr("Back to the table"), 14, Vector2(16, 7))
	_back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_back.visible = false
	_back.pressed.connect(back_to_table)
	row.add_child(_back)
	_import = PlayScreen.ghost_button(tr("Import / Export"), 14, Vector2(16, 7))
	_import.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_import.pressed.connect(_on_import_export)
	row.add_child(_import)
	_play = PlayScreen.gold_button(tr("Play with this deck").to_upper(), 15, Vector2(24, 10))
	_play.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_play.pressed.connect(_on_play)
	row.add_child(_play)
	if is_cube:
		var od := PlayScreen.gold_button(tr("Open a draft").to_upper(), 15, Vector2(24, 10))
		od.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		od.pressed.connect(func() -> void:
			if shell != null and shell.has_method("open_cube_draft") and _draft != null:
				shell.open_cube_draft(deck_id, _draft.deck().name))
		row.add_child(od)
		_name.max_length = CUBE_NAME_MAX
		_name.placeholder_text = tr("Cube name")
		_name.tooltip_text = tr("Cube name")
		_format.visible = false
		_play.visible = false
		cover_frame.visible = false
	return head


func _label(size: int, color: Color, weight: int, text: String = "") -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


# --- accessori (test, strumenti, Task 18) ----------------------------------------------------------

func piles() -> DeckPiles:
	return _piles


func stats() -> DeckStats:
	return _stats


func sideboard() -> SideboardStrip:
	return _side


func search_slot() -> PanelContainer:
	return _search_slot


func name_field() -> LineEdit:
	return _name


func play_button() -> Button:
	return _play


func import_button() -> Button:
	return _import


func try_again_button() -> Button:
	return _try_again


func count_text() -> String:
	return _count.text


func format_text() -> String:
	return _format.text


func status_text() -> String:
	return _status.text


func status_tooltip() -> String:
	return _status.tooltip_text


func error_text() -> String:
	return _message.text if _message.visible else ""


## "saved", "saving" oppure "error".
func save_state() -> String:
	if _failed:
		return "error"
	if _awaiting or not _timer.is_stopped() or (_draft != null and _draft.dirty):
		return "saving"
	return "saved"


# --- vista --------------------------------------------------------------------------------------

func _render(full: bool = false) -> void:
	_render_queued = false
	var has := _draft != null
	_body.visible = has
	_play.disabled = not has
	_import.disabled = not has
	if not has:
		_name.text = ""
		_name.editable = false
		_count.text = ""
		_format.text = ""
		_format.disabled = true
		_legal.visible = false
		_issues_box.visible = false
		_back.visible = return_to.get("kind") == "table"
		_sync_status()
		return
	var d := _draft.deck()
	_name.editable = true
	if not _name.has_focus():
		_name.text = d.name
	if is_cube:
		_render_cube(d, full)
		return
	_format.disabled = false
	var fl := format_label()
	_format.text = fl if fl != "" else tr("Set format")
	_format.tooltip_text = (tr("Format: %s. Change") % fl) if fl != "" else tr("Set format")
	_back.visible = return_to.get("kind") == "table"
	_render_legality()
	_count.text = _count_label(d.count("main") + d.commanders.size(), d.count("sideboard"))
	var cov := _cover_name(d)
	var tex: Texture2D = _card_texture(cov, "artCrop") if cov != "" else null
	_cover.texture = tex
	_bg_art.texture = tex
	_piles.render(full)
	_stats.update(_draft)
	_side.refresh()
	_sync_status()


func _count_label(main: int, side: int) -> String:
	return tr("%d cards + %d sideboard") % [main, side]


## Nome del formato del deck (`Ve` dell'editor del sito), "" senza formatId.
func format_label() -> String:
	if _draft == null:
		return ""
	var d := _draft.deck()
	return FormatChoices.deck_label(d.format, d.format_id, _catalog_formats())


## Formato del verdetto mostrato (`He` del sito): quello del deck, "Commander" per un deck
## commander senza formato, "" per gli altri senza formato (nessun verdetto proprio, Task 7).
func verdict_label() -> String:
	var fl := format_label()
	if fl != "":
		return fl
	return "Commander" if _draft != null and _draft.deck().format == "commander" else ""


func _catalog_formats() -> Array:
	return decks.formats_known() if decks != null and decks.has_method("formats_known") else []


## Copertina: quella scelta, altrimenti la prima carta che non è una terra (come il sito).
func _cover_name(d: Deck) -> String:
	if d.cover != "":
		return d.cover
	for c in d.main:
		if not DeckDraft.is_land(_card_info(c.name)):
			return c.name
	return d.main[0].name if not d.main.is_empty() else ""


func _sync_status() -> void:
	var st := save_state() if _draft != null else ""
	match st:
		"error":
			_status.text = tr("Not saved")
			_status.add_theme_color_override("font_color", RED)
			_status.tooltip_text = _failed_message
		"saving":
			_status.text = tr("Saving…")
			_status.add_theme_color_override("font_color", DIM)
			_status.tooltip_text = ""
		"saved":
			_status.text = tr("Saved")
			_status.add_theme_color_override("font_color", DIM)
			_status.tooltip_text = ""
		_:
			_status.text = ""
	_try_again.visible = st == "error"


func _set_message(text: String) -> void:
	_message.text = text
	_message.visible = text != ""


func _card_info(card_name: String) -> Dictionary:
	if catalog == null or not catalog.has_method("info"):
		return {}
	var v: Variant = catalog.info(card_name)
	return v if v is Dictionary else {}


func _card_texture(card_name: String, size: String = "normal") -> Texture2D:
	if catalog == null or card_name == "":
		return null
	var t: Texture2D = catalog.texture(card_name, size)
	if catalog.has_method("placeholder") and t == catalog.placeholder():
		return null
	return t


## Immagine di una carta del deck nelle pile e nella galleria: la stampa scelta (`setCode` e
## `collectorNumber`), con l'immagine delle stampe di `CardSearch` (cache condivisa; la prima volta
## una `GET /api/cards/printings` per nome, al massimo una per apertura dell'editor); finché non è
## pronta, l'immagine predefinita del nome.
func _pile_texture(card: DeckCard) -> Texture2D:
	if card == null:
		return null
	if card.printing != "" and catalog != null and catalog.has_method("printing_texture"):
		var p := _printing_item(card.name, card.printing)
		if not p.is_empty() and str(p.get("id", "")) != "":
			_printing_ids[str(p["id"])] = true
			var t: Texture2D = catalog.printing_texture(str(p["id"]), str(p.get("image", "")), "normal")
			if t != null and not (catalog.has_method("placeholder") and t == catalog.placeholder()):
				return t
	return _card_texture(card.name)


func _printing_item(card_name: String, printing: String) -> Dictionary:
	if not _printing_art.has(card_name):
		_load_printing_art(card_name)
		return {}
	for p in _printing_art[card_name]:
		if p is Dictionary and str(p.get("printing", "")) == printing:
			return p
	return {}


func _load_printing_art(card_name: String) -> void:
	if _printing_asked.has(card_name) or search == null or not search.has_method("printings"):
		return
	_printing_asked[card_name] = true
	var items: Variant = await search.printings(card_name)
	if not is_instance_valid(self) or _closed:
		return
	_printing_art[card_name] = items if items is Array else []
	if _piles != null:
		_piles.redraw_cards()


func _queue_render() -> void:
	if _render_queued:
		return
	_render_queued = true
	_render.call_deferred()


func _on_info_ready(card_name: String) -> void:
	if _draft == null:
		return
	if _draft.copies(card_name, "main") > 0 or _draft.copies(card_name, "sideboard") > 0:
		_queue_render()


func _on_texture_ready(card_name: String, _size: String) -> void:
	if _draft == null:
		return
	# `card_name` è lo `scryfallId` per le immagini delle stampe.
	if _draft.copies(card_name, "main") > 0 or _draft.copies(card_name, "sideboard") > 0 \
			or _printing_ids.has(card_name):
		_piles.redraw_cards()
	if card_name == _cover_name(_draft.deck()):
		_queue_render()


# --- modifiche e salvataggio --------------------------------------------------------------------

func _on_draft_changed() -> void:
	if _closed:
		return
	if not is_cube:
		_check_legality()
	if _draft.dirty:
		# Una modifica nuova dopo un errore riparte dalla versione del server mostrata.
		_failed = false
		_failed_draft = null
		if _timer.is_inside_tree():
			_timer.start(save_delay)
	_render()


func _commit_name(text: String) -> void:
	if _draft == null:
		return
	var n := text.strip_edges().left(CUBE_NAME_MAX if is_cube else NAME_MAX)
	if n == "":
		_name.text = _draft.deck().name
		return
	var old := _draft.deck().name
	if n == old:
		return
	_draft.set_name(n)
	# L'Undo vive in `DeckToasts` (figlio della Shell): funziona anche dopo l'uscita dall'editor.
	var notes := _toasts()
	if notes != null:
		notes.toast(tr("Renamed to %s.") % n, notes.undo_rename.bind(weakref(self), deck_id, old))


## Undo della rinomina con l'editor ancora aperto sul deck: torna nella bozza (e si salva con il
## resto). false se l'editor non può farlo (chiuso, altro deck).
func undo_rename(id: String, old_name: String) -> bool:
	if _closed or _draft == null or id != deck_id or not is_inside_tree():
		return false
	_draft.set_name(old_name)
	return true


func _flush() -> void:
	_timer.stop()
	if _closed or _draft == null or not _draft.dirty or decks == null:
		_sync_status()
		return
	_draft.dirty = false
	_sent = _draft.to_deck()
	_awaiting = true
	_remote_retry = false
	_failed = false
	_failed_draft = null
	decks.save(_sent)
	_sync_status()


## "Try again": riapplica le modifiche non salvate e le rimanda subito. Riaperto l'editor dopo un
## errore (le modifiche sono solo in `Decks`), le rimanda `Decks.retry_save`.
func retry() -> void:
	if not _failed or _draft == null or _closed:
		return
	var again := _failed_draft
	_failed = false
	_failed_draft = null
	_failed_message = ""
	if again == null:
		if decks != null and decks.has_method("retry_save"):
			_awaiting = true
			_remote_retry = true
			decks.retry_save(deck_id)
		_render()
		return
	_draft.replace(again)
	_draft.dirty = true
	_flush()
	_render()


## Ultima versione nota del server: i campi del `PUT` di `Decks.server_fields` (aggiornati a ogni
## `PUT` riuscito, anche con altri salvataggi in coda) sopra il deck aperto; null se `Decks` non
## la conosce.
func _server_deck() -> Deck:
	if _server == null:
		return null
	var fields: Dictionary = decks.server_fields(deck_id) if decks != null and decks.has_method("server_fields") else {}
	if fields.is_empty():
		return null
	var raw: Dictionary = _server.raw.duplicate(true)
	raw.merge(fields, true)
	raw["id"] = deck_id
	var d := Deck.from_dict(raw)
	return d


func _on_put_saved(id: String) -> void:
	if id != deck_id or _closed:
		return
	var d := _server_deck()
	if d != null:
		_server = d


func _on_saved(id: String) -> void:
	if id != deck_id or _closed:
		return
	_awaiting = false
	var d := _server_deck()
	if d != null:
		_server = d
	elif _sent != null:
		_server = _sent
	# "Try again" dopo la riapertura: la vista prende la versione salvata.
	if _remote_retry and _draft != null and not _draft.dirty and _timer.is_stopped() and _server != null:
		_draft.replace(_server)
	_remote_retry = false
	_sync_status()


func _on_save_failed(id: String, message: String) -> void:
	if id != deck_id or _closed or _draft == null:
		return
	_awaiting = false
	_remote_retry = false
	_timer.stop()
	_failed = true
	_failed_message = message
	_failed_draft = _draft.to_deck()
	# Come il sito: la vista torna all'ultima versione del server (con i PUT già riusciti).
	var srv := _server_deck()
	if srv != null:
		_server = srv
	if _server != null:
		_draft.replace(_server)
	_draft.dirty = false
	_render()


## Il deck è stato eliminato: niente più salvataggi. Se l'editor è la schermata davanti si torna a
## Decks; sotto una partita (o fuori dalla Shell) si chiude solo l'editor, la partita resta.
func _on_deleted(id: String) -> void:
	if id != deck_id or _closed:
		return
	_closed = true
	_timer.stop()
	_body.visible = false
	_play.disabled = true
	_import.disabled = true
	_set_message(tr("This deck has been deleted."))
	if shell == null or not shell.has_method("show_screen"):
		return
	var current: Variant = shell.current_screen() if shell.has_method("current_screen") else null
	var game: bool = shell.game_open() if shell.has_method("game_open") else false
	if current == self and not game:
		shell.show_screen("decks")


func is_closed() -> bool:
	return _closed


# --- chiusura della finestra --------------------------------------------------------------------

## Chiusura dell'app (`Decks.closing`, il coordinatore unico): le modifiche in sospeso partono
## subito; l'attesa delle risposte e l'uscita sono di `Decks`.
func _on_app_closing() -> void:
	if not _closed:
		before_leave()


# --- azioni -------------------------------------------------------------------------------------

func _on_play() -> void:
	if _draft == null:
		return
	before_leave()
	if shell == null:
		return
	var id := deck_id
	shell.show_screen("play")
	var s: Variant = shell.current_screen()
	if s != null and s.has_method("preselect_deck"):
		s.preselect_deck(id)


func _on_import_export() -> void:
	if is_cube:
		_open_cube_io_menu()
		return
	open_import_export("import")


# --- modalità cube (fase 4) ----------------------------------------------------------------------

func _render_cube(d: Deck, full: bool) -> void:
	_format.visible = false
	_legal.visible = false
	_issues_box.visible = false
	_play.visible = false
	_side.visible = false
	_back.visible = false
	var n := d.count("main")
	var meta: Array = DecksCore.cube_meta(n, str(d.raw.get("source", "manual")), str(d.raw.get("cubecobraId", "")) if d.raw.get("cubecobraId") != null else "")
	_count.text = str(meta[0])
	_cube_link.text = str(meta[1])
	_cube_link.visible = str(meta[1]) != ""
	_piles.render(full)
	_stats.update(_draft)
	_sync_status()


## Testo sotto il nome del cube ("N cards · Made here" o "… · Imported from Cube Cobra").
## Gestore dei toast della libreria dell'editor (deck o cube).
func _toasts() -> DeckToasts:
	return DeckToasts.of(shell, decks, "CubeToasts" if is_cube else DeckToasts.NODE_NAME)


func meta_text() -> String:
	return _count.text


func cubecobra_link() -> LinkButton:
	return _cube_link


func build_draft() -> DeckDraft:
	return _draft


func _open_cube_card_menu(card_name: String, at: Vector2) -> void:
	_menu_args = [card_name, "main", at]
	var n := _draft.copies(card_name, "main")
	if n <= 0:
		return
	_card_menu.clear()
	_menu_actions.clear()
	_card_menu.add_separator(card_name)
	_card_menu.add_item(tr("%d in this cube") % n)
	_card_menu.set_item_disabled(_card_menu.item_count - 1, true)
	_card_item(tr("One fewer"), func() -> void: _draft.remove(card_name, "main"))
	_card_item(tr("One more"), func() -> void: _draft.add(card_name, "main"))
	_card_menu.add_separator()
	_card_item(tr("Remove all %d from the cube") % n if n > 1 else tr("Remove from the cube"),
			remove_card.bind(card_name, ["main"]))
	_card_menu.reset_size()
	if is_inside_tree():
		_card_menu.popup(Rect2i(Vector2i(at), Vector2i.ZERO))


## Menu "Import / Export" del cube: una lista, Cube Cobra, export.
func _open_cube_io_menu() -> void:
	if _draft == null or _closed:
		return
	if _io_menu == null:
		_io_menu = PopupMenu.new()
		_io_menu.id_pressed.connect(_on_cube_io_menu)
		add_child(_io_menu)
	_io_menu.clear()
	_io_menu.add_item(tr("Paste a list…"), 0)
	_io_menu.add_item(tr("Import from Cube Cobra…"), 1)
	var n := _draft.count("main")
	_io_menu.set_item_tooltip(1, tr("Replaces the %d cards in this cube") % n if n > 0 else tr("Fills this cube"))
	_io_menu.add_item(tr("Export…"), 2)
	_io_menu.reset_size()
	var r := _import.get_global_rect()
	_io_menu.popup(Rect2i(Vector2i(r.position + Vector2(0, r.size.y)), Vector2i.ZERO))


func _on_cube_io_menu(i: int) -> void:
	if i == 0:
		open_import_export("import")
	elif i == 1:
		open_cubecobra_import()
	elif i == 2:
		open_import_export("export")


## "Import from Cube Cobra…" dell'editor: aggiorna questo cube come il sito (nome, descrizione,
## carte e provenienza) e lo rilegge.
func open_cubecobra_import() -> void:
	if _draft == null or _closed:
		return
	_io.cube_importer = decks
	if not _io.cubecobra_ready.is_connected(_on_cube_imported):
		_io.cubecobra_ready.connect(_on_cube_imported)
	_io.open_cubecobra(_draft.count("main"))


func _on_cube_imported(cube: Dictionary) -> void:
	if decks == null or not decks.has_method("update_cube"):
		return
	var cards: Array = cube.get("cards", [])
	var fields := {"name": cube.get("name", _draft.deck().name if _draft != null else ""),
		"description": cube.get("description"), "cards": cards, "source": "cubecobra",
		"cubecobraId": cube.get("cubecobraId")}
	var ok: bool = await decks.update_cube(deck_id, fields)
	if not is_instance_valid(self):
		return
	if not ok:
		if shell != null:
			shell.show_toast(str(decks.get("last_error")) if decks.get("last_error") != null else tr("The cube could not be made."))
		return
	var total := 0
	for c in cards:
		total += int(c.get("count", 1)) if c is Dictionary else 0
	if shell != null:
		shell.show_toast(tr("Imported %d cards from Cube Cobra.") % total)
	await open(deck_id, return_to)


# --- Task 18: ricerca, legalità, formato, copertina, menu della carta, import/export ------------

func _build_search() -> void:
	_search_panel = CardSearchPanel.new()
	_search_panel.search = search
	_search_panel.catalog = catalog
	_search_panel.local = local
	_search_panel.draft = _draft
	_search_slot.add_child(_search_panel)
	if is_cube and _search_panel.zone_button("sideboard") != null:
		_search_panel.zone_button("sideboard").visible = false
	_search_slot.visible = true


func _build_dialogs() -> void:
	_card_menu = PopupMenu.new()
	DeckListScreen._style_menu(_card_menu)
	_card_menu.id_pressed.connect(_on_card_menu_id)
	add_child(_card_menu)
	_format_picker = FormatPicker.new()
	_format_picker.picked.connect(set_format_label)
	add_child(_format_picker)
	_art = PrintingPicker.new()
	_art.catalog = catalog
	_art.search = search
	_art.printing_picked.connect(func(n: String, p: String) -> void:
		if _draft != null and not _closed:
			_draft.set_printing(n, p))
	_art.cover_picked.connect(apply_cover)
	add_child(_art)
	_io = ImportExportDialog.new()
	_io.import_ready.connect(_on_import_ready)
	add_child(_io)


func search_panel() -> CardSearchPanel:
	return _search_panel


func format_button() -> Button:
	return _format


func format_picker() -> FormatPicker:
	return _format_picker


func art_picker() -> PrintingPicker:
	return _art


func io_dialog() -> ImportExportDialog:
	return _io


func back_button() -> Button:
	return _back


func legal_button() -> Button:
	return _legal


## Testo della legalità ("" se nascosta).
func legal_text() -> String:
	return _legal.text if _legal.visible else ""


func issues_box() -> Control:
	return _issues_box


## Righe di "What is not legal" mostrate.
func issue_texts() -> Array:
	var out: Array = []
	if not _issues_box.visible:
		return out
	for r in _issues_list.get_children():
		if r.has_meta("text"):
			out.append(r.get_meta("text"))
	return out


# --- legalità -----------------------------------------------------------------------------------

func _check_legality() -> void:
	if _draft == null or legality == null or _closed:
		return
	_checking = true
	legality.check(_draft.deck())


func _on_verdict(result: Dictionary) -> void:
	if _closed or _draft == null:
		return
	_verdict = result
	_checking = false
	_render_legality()


func _render_legality() -> void:
	if is_cube:
		_legal.visible = false
		_issues_box.visible = false
		return
	var vl := verdict_label()
	var n := _draft.deck().count("main") + _draft.deck().commanders.size() if _draft != null else 0
	if _draft == null or vl == "" or n == 0:
		_legal.visible = false
		_issues_box.visible = false
		return
	_legal.visible = true
	var legal: Variant = _verdict.get("legal") if not _checking else null
	var issues: Array = _verdict.get("issues", []) if legal == false else []
	if not _checking and str(_verdict.get("error", "")) != "":
		_legal.text = tr(DeckLegality.CHECK_ERROR) + " " + tr("Try again")
		_legal_color(DIM)
	elif legal == true:
		_legal.text = "✓ " + tr("Legal in %s") % vl
		_legal_color(GREEN)
	elif legal == false:
		var it := tr("1 issue") if issues.size() == 1 else tr("%d issues") % issues.size()
		_legal.text = "! " + tr("Not legal · %s") % it
		_legal_color(RED)
	else:
		_legal.text = tr("Checking…")
		_legal_color(DIM)
	_legal.tooltip_text = tr("What is not legal") if legal == false else ""
	_render_issues(issues if legal == false and _issues_open else [])


func _legal_color(c: Color) -> void:
	_legal.add_theme_color_override("font_color", c)
	_legal.add_theme_color_override("font_hover_color", c.lightened(0.3))


func _on_legal_pressed() -> void:
	if not _checking and str(_verdict.get("error", "")) != "":
		_check_legality()
		_render_legality()
		return
	if _verdict.get("legal") == false:
		_issues_open = not _issues_open
		_render_legality()


func _render_issues(issues: Array) -> void:
	for c in _issues_list.get_children():
		_issues_list.remove_child(c)
		c.queue_free()
	_issues_box.visible = not issues.is_empty()
	for i in issues:
		var msg := str(i.get("message", ""))
		var card := str(i.get("cardName", "")) if i.get("cardName") is String else ""
		var code := str(i.get("code", ""))
		var text := msg
		if code == "UNRECOGNIZED" and card != "" and not msg.contains(card):
			text = "%s %s" % [card, msg]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.set_meta("text", text)
		var bang := _label(14, RED, 800, "!")
		bang.custom_minimum_size = Vector2(10, 0)
		row.add_child(bang)
		var l := _label(14, INK, 500, text)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		if card != "" and (_draft.copies(card, "main") > 0 or _draft.copies(card, "sideboard") > 0) \
				and code != "TOO_MANY_COPIES":
			var rm := DeckDialog.flat_button(tr("Remove it"), 13, GOLD2)
			rm.pressed.connect(remove_card.bind(card))
			row.add_child(rm)
		_issues_list.add_child(row)
	var sc := _issues_list.get_parent() as ScrollContainer
	if sc != null:
		sc.custom_minimum_size.y = minf(issues.size() * 24.0, 120.0)


## Toglie tutte le copie di `card_name` dalle zone `zones` (`Ht` del sito): toast "Removed N X."
## con Undo, che rimette copie e stampa.
func remove_card(card_name: String, zones: Array = DeckDraft.ZONES) -> void:
	if _draft == null or _closed:
		return
	var taken: Array = []
	var total := 0
	for z in zones:
		var c := _card(card_name, z)
		var n := _draft.copies(card_name, z)
		if n > 0:
			taken.append([z, n, c.printing if c != null else ""])
			total += n
			_draft.remove(card_name, z, n)
	if total == 0:
		return
	var notes := _toasts()
	if notes != null:
		notes.toast(tr("Removed %d %s.") % [total, card_name], _undo_remove.bind(card_name, taken))


func _undo_remove(card_name: String, taken: Array) -> void:
	if _draft == null or _closed:
		return
	for t in taken:
		_draft.add(card_name, t[0], t[1], t[2])


# --- formato ------------------------------------------------------------------------------------

## "Set format": il selettore con l'elenco statico e il catalogo del server, e accanto a ogni
## formato la legalità del deck (`by_format` del verdetto).
func open_format_picker() -> void:
	if _draft == null or _closed:
		return
	if decks != null and decks.has_method("format_catalog"):
		_catalog_then(decks, _show_format_picker)
	else:
		_show_format_picker([])


## `Decks.format_catalog` fuori dall'istanza: se l'editor si libera prima, la risposta si scarta.
static func _catalog_then(dk: Node, done: Callable) -> void:
	var server: Array = await dk.format_catalog()
	if done.is_valid():
		done.call(server)


func _show_format_picker(server: Array) -> void:
	if _draft == null or _closed or not is_inside_tree():
		return
	var choices := FormatChoices.choices(server)
	var notes := {}
	var by_format: Dictionary = _verdict.get("by_format", {}) if not _checking else {}
	for c in choices:
		var v: Variant = by_format.get(c["format_id"])
		if v is Dictionary:
			var k: int = (v.get("issues", []) as Array).size()
			notes[c["format_id"]] = {"ok": v.get("legal") == true,
				"text": tr("Legal") if v.get("legal") == true else (tr("1 issue") if k == 1 else tr("%d issues") % k)}
	var fl := format_label()
	_format_picker.open_picker(choices, fl, [fl] if fl != "" else [], tr("Format"), notes)


## Formato scelto per etichetta ("" = "No format"), come `rn` del sito: un toast con Undo.
func set_format_label(label: String) -> void:
	if _draft == null or _closed:
		return
	var d := _draft.deck()
	if label == "":
		_draft.set_format(d.format, "")
		return
	var c := FormatChoices.find(FormatChoices.choices(_catalog_formats()), label)
	if c.is_empty():
		return
	var prev := [d.format, d.format_id]
	if prev[0] == c["bucket"] and prev[1] == c["format_id"]:
		return
	_draft.set_format(c["bucket"], c["format_id"])
	var notes := _toasts()
	if notes != null:
		notes.toast(tr("%s is now %s.") % [d.name, tr(label)], _undo_format.bind(prev[0], prev[1]))


func _undo_format(bucket: String, format_id: String) -> void:
	if _draft != null and not _closed:
		_draft.set_format(bucket, format_id)


# --- copertina ----------------------------------------------------------------------------------

func open_cover_picker() -> void:
	if _draft == null or _closed:
		return
	var d := _draft.deck()
	var cards: Array = []
	for n in d.commanders:
		cards.append({"name": n})
	for c in d.main + d.sideboard:
		cards.append({"name": c.name, "set_code": c.set_code, "collector_number": c.collector_number})
	_art.open_cover(d.name, cards, d.cover if d.cover_chosen else "")


## Copertina (`PATCH`, U4): null = "Automatic". La vista cambia subito; un errore la rimette com'era.
func apply_cover(cover: Variant) -> void:
	if _draft == null or _closed:
		return
	var d := _draft.deck()
	var prev: Variant = null
	if d.cover_chosen and d.cover != "":
		prev = {"cardName": d.cover, "setCode": d.cover_set_code if d.cover_set_code != "" else null,
			"collectorNumber": d.cover_collector_number if d.cover_collector_number != "" else null}
	_show_cover(cover)
	if decks == null or not decks.has_method("set_cover"):
		return
	_cover_then(decks, shell, deck_id, cover, _on_cover_done.bind(deck_id, prev))


## `PATCH` della copertina fuori dall'istanza: il toast (anche d'errore) esce comunque, la vista
## si sistema solo se l'editor c'è ancora.
static func _cover_then(dk: Node, sh: Node, id: String, cover: Variant, done: Callable) -> void:
	var ok: bool = await dk.set_cover(id, cover)
	var notes := DeckToasts.of(sh, dk, "CubeToasts" if dk.get("kind") == "cube" else DeckToasts.NODE_NAME) if sh != null and is_instance_valid(sh) else null
	if notes != null:
		notes.toast(TranslationServer.translate("Changed the cover.") if ok
				else TranslationServer.translate("The cover could not be changed. Try again in a moment."))
	if done.is_valid():
		done.call(ok)


func _on_cover_done(ok: bool, id: String, prev: Variant) -> void:
	if not ok and not _closed and id == deck_id:
		_show_cover(prev)


func _show_cover(cover: Variant) -> void:
	if _draft == null:
		return
	if cover is Dictionary:
		_draft.set_cover(str(cover.get("cardName", "")))
		var d := _draft.deck()
		d.cover_set_code = Card.to_str(cover.get("setCode"))
		d.cover_collector_number = Card.to_str(cover.get("collectorNumber"))
	else:
		_draft.set_cover("")


# --- menu della carta ---------------------------------------------------------------------------

## Menu del tasto destro su una carta del deck (`Jt`/`Gt` del sito).
func open_card_menu(card_name: String, zone: String, at: Vector2) -> void:
	if _draft == null or _closed:
		return
	if is_cube:
		_open_cube_card_menu(card_name, at)
		return
	_menu_args = [card_name, zone, at]
	var n := _draft.copies(card_name, zone)
	if n <= 0:
		return
	var d := _draft.deck()
	var other := tr("sideboard") if zone == "main" else tr("main deck")
	_card_menu.clear()
	_menu_actions.clear()
	_card_menu.add_separator(card_name)
	_card_menu.add_item(tr("%d in the main deck") % n if zone == "main" else tr("%d in the sideboard") % n)
	_card_menu.set_item_disabled(_card_menu.item_count - 1, true)
	_card_item(tr("One fewer"), func() -> void: _draft.remove(card_name, zone))
	_card_item(tr("One more"), func() -> void: _draft.add(card_name, zone))
	_card_menu.add_separator()
	var to := "sideboard" if zone == "main" else "main"
	_card_item(tr("Move 1 to the %s") % other, func() -> void: _draft.move(card_name, zone, to, 1))
	if n > 1:
		_card_item(tr("Move all %d to the %s") % [n, other], func() -> void: _draft.move(card_name, zone, to, n))
	if d.format == "commander" and d.commanders.size() < 2 and not d.commanders.has(card_name):
		_card_item(tr("Make commander"), func() -> void: _draft.set_commander(card_name, true))
	if zone == "sideboard" and FormatChoices.has_companion(_catalog_formats(), d.format_id):
		if d.companion == card_name:
			_card_item(tr("Not the companion"), _set_companion.bind(""))
		else:
			_card_item(tr("Make companion"), _set_companion.bind(card_name))
	_card_menu.add_separator()
	var card := _card(card_name, zone)
	_card_item(tr("Use as cover art"), func() -> void:
		apply_cover({"cardName": card_name, "setCode": card.set_code if card != null and card.set_code != "" else null,
			"collectorNumber": card.collector_number if card != null and card.collector_number != "" else null}))
	_card_item(tr("Change printing…"), func() -> void:
		_art.open_printings(card_name, card.printing if card != null else ""))
	_card_menu.add_separator()
	_card_item(tr("Remove from the deck") if zone == "main" else tr("Remove from the sideboard"),
			remove_card.bind(card_name, [zone]))
	_card_menu.reset_size()
	var pos := Vector2i(at)
	if is_inside_tree():
		var vs := get_viewport_rect().size
		pos.x = clampi(pos.x, 0, maxi(0, int(vs.x) - _card_menu.size.x))
		pos.y = clampi(pos.y, 0, maxi(0, int(vs.y) - _card_menu.size.y))
		_card_menu.popup(Rect2i(pos, Vector2i.ZERO))


## Arrivato il catalogo dei formati: nomi, e il menu della carta aperto prende "Make companion".
func _on_formats_changed() -> void:
	_queue_render()
	if _card_menu != null and _card_menu.visible and _menu_args.size() == 3:
		open_card_menu(_menu_args[0], _menu_args[1], _menu_args[2])


func _card(card_name: String, zone: String) -> DeckCard:
	for c in _draft.cards(zone):
		if c.name == card_name:
			return c
	return null


func _set_companion(card_name: String) -> void:
	if _draft == null or _closed:
		return
	var old := _draft.deck().companion
	_draft.set_companion(card_name)
	var notes := _toasts()
	if notes != null:
		notes.toast(tr("%s is your companion.") % card_name if card_name != "" \
				else tr("%s is no longer your companion.") % old, _set_companion_quiet.bind(old))


func _set_companion_quiet(card_name: String) -> void:
	if _draft != null and not _closed:
		_draft.set_companion(card_name)


func _card_item(text: String, action: Callable) -> void:
	var id := _menu_actions.size()
	_card_menu.add_item(text, id)
	_menu_actions[id] = action


func _on_card_menu_id(id: int) -> void:
	var a: Variant = _menu_actions.get(id)
	if a is Callable and (a as Callable).is_valid() and _draft != null and not _closed:
		(a as Callable).call()


## Voci del menu della carta aperto (senza separatori).
func card_menu_labels() -> Array:
	var out: Array = []
	for i in _card_menu.item_count:
		if not _card_menu.is_item_separator(i):
			out.append(_card_menu.get_item_text(i))
	return out


## Sceglie la voce `text` del menu della carta, come un clic.
func choose_card_menu(text: String) -> bool:
	for i in _card_menu.item_count:
		if _card_menu.get_item_text(i) == text and not _card_menu.is_item_separator(i) \
				and not _card_menu.is_item_disabled(i):
			_card_menu.hide()
			_on_card_menu_id(_card_menu.get_item_id(i))
			return true
	return false


# --- import / export e ritorno ------------------------------------------------------------------

func open_import_export(tab: String = "import") -> void:
	if _draft == null or _closed:
		return
	_io.open_editor(_draft.deck(), tab)


## Import nell'editor: sostituisce le carte (la conferma l'ha già chiesta il dialogo).
func _on_import_ready(p: Dictionary) -> void:
	if _draft == null or _closed:
		_io.fail(tr("This deck has been deleted."))
		return
	var d := _draft.deck()
	var old_name := d.name
	if is_cube:
		# Un cube ha solo il main: la sideboard della lista vi si aggiunge, comandanti a parte.
		_draft.set_cards((p["main"] as Array) + (p["sideboard"] as Array), [], [], "")
		_io.hide()
		return
	_draft.set_cards(p["main"], p["sideboard"], p["commanders"], str(p.get("companion", "")))
	# Come `Rt` del sito: con i comandanti cambia solo il bucket; il nome dell'import solo se il
	# deck non ne ha uno (`$t`: vuoto o "Untitled").
	if not (p["commanders"] as Array).is_empty() and d.format != "commander":
		_draft.set_format("commander", d.format_id)
	var n := str(p.get("name", "")).strip_edges()
	if n != "" and (old_name.strip_edges() == "" or old_name.strip_edges() == "Untitled"):
		_draft.set_name(n.left(NAME_MAX))
	_io.finish()
	var count := DeckDraft.total(p["main"]) + DeckDraft.total(p["sideboard"]) + (p["commanders"] as Array).size()
	var notes := _toasts()
	if notes != null:
		notes.toast((tr("1 card imported from %s.") % p.get("source_label", "")) if count == 1
				else tr("%d cards imported from %s.") % [count, p.get("source_label", "")])


## "Back to the table": salva e torna al tavolo da cui si è arrivati.
func back_to_table() -> void:
	if return_to.get("kind") != "table" or shell == null or not shell.has_method("open_table"):
		return
	before_leave()
	shell.open_table(str(return_to.get("id", "")))


## true con modifiche in sospeso o un salvataggio in corso: la shell non porta altrove da sola
## (passaggi alla run classificata).
func blocks_takeover() -> bool:
	return decks != null and deck_id != "" and (decks.is_dirty(deck_id) or decks.is_saving(deck_id))
