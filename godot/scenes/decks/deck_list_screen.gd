class_name DeckListScreen
extends Control
## Schermata Decks (con le cartelle come il sito: decisione dell'utente 2026-12-29,
## niente pannello a sinistra). In alto "Your decks", "New folder", "Import" e "New deck"; sotto
## il selettore Deck/Cube (Cube è un segnaposto fino alla fase 4), la ricerca "Search decks or a
## card in them", griglia o elenco e il menu "View and sort" ("In folders" / "One list" e gli
## ordinamenti del sito). "In folders" mostra prima i deck senza cartella, poi ogni cartella come
## sezione comprimibile con i suoi deck e le sottocartelle (`He` di `DecksPage`); una cartella
## chiusa mostra le prime copertine. La ricerca e "One list" danno un elenco solo, con il percorso
## della cartella su ogni deck.
##
## Menu del deck: Open, Rename, Set format…, Change cover, Move to…, Duplicate, Export, Delete (più
## "No format" e, con "Your order", "Move up"/"Move down", come il sito). Menu della cartella come
## il sito: New deck here, New folder inside, Rename, Move to…, Delete folder. Un deck si sposta
## anche trascinandolo su una cartella. Le azioni mostrano i toast del sito con "Undo";
## l'eliminazione passa da `Decks.delete_with_undo` (toast "Deleted <name>." per
## `UNDO_TOAST_SECS`, che si chiude se il deck torna nell'elenco da solo), e così le cartelle
## (`Decks.delete_folder_with_undo`, come `removeFolder` del sito). Toast, Undo ed errori passano
## da `DeckToasts`, figlio della Shell, che vive più della schermata. Come il sito si vedono 8
## deck per cartella (e 8 nell'elenco piatto), con "Show N more" / "Show fewer".
##
## Vista, ordinamento e cartelle chiuse si ricordano in `Settings` (sezione `decks`), come il
## `localStorage` del sito.
##
## Task 18: "Import" apre `ImportExportDialog` (crea un deck nuovo e lo apre), "Export" lo stesso
## dialogo sull'export; "Set format…" il `FormatPicker` (elenco statico più il catalogo del server,
## con i formati recenti), "Change cover" la griglia d'arte di `PrintingPicker`. Legalità come il
## sito (`library-legality` di `DecksPage`): `GET /api/decks/legality` quando cambiano i deck, poi
## di nuovo solo con `pending > 0`, a 2 s·2^n fino a 60 s; un deck non legale ha "!" sul formato e
## "Show the issues" in cima al suo menu, che apre l'editor con l'elenco dei problemi.


## Cartella disegnata (le icone del sito: chiusa, oppure aperta).
class FolderIcon extends Control:
	var open := false
	var color := Color("#a99a82")

	func _init(is_open: bool, c: Color) -> void:
		open = is_open
		color = c
		custom_minimum_size = Vector2(22, 18)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var y0 := (size.y - 15.0) / 2.0
		var p := func(x: float, y: float) -> Vector2: return Vector2(x, y0 + y)
		if open:
			draw_polyline(PackedVector2Array([p.call(2, 13), p.call(2, 1.5), p.call(8, 1.5), p.call(10, 3.5),
				p.call(17, 3.5), p.call(17, 6)]), color, 1.5, true)
			draw_polyline(PackedVector2Array([p.call(2, 13), p.call(5, 6.5), p.call(20, 6.5), p.call(17, 13),
				p.call(2, 13)]), color, 1.5, true)
		else:
			draw_polyline(PackedVector2Array([p.call(2, 1.5), p.call(8, 1.5), p.call(10, 3.5), p.call(19, 3.5),
				p.call(19, 13), p.call(2, 13), p.call(2, 1.5)]), color, 1.5, true)
			draw_line(p.call(2, 6.5), p.call(19, 6.5), color, 1.5, true)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const LINE := Color(1, 1, 1, 0.09)
## Ordinamenti dei deck del sito (`Ne.deck`) con i loro testi (`Me`).
const SORTS := ["edited", "name", "format", "manual"]
const SORT_LABELS := {"edited": "Last edited", "name": "Name", "format": "Format", "manual": "Your order"}
const DECKS_STALE_SECS := 30.0
## Ritardo della ricerca nelle carte (`vt(…, 250)`) e lunghezza minima (2), come il sito.
const SEARCH_DELAY := 0.25
const SEARCH_MIN := 2
const TILE_MIN_W := 230.0
const GRID_GAP := 14
const INDENT := 22
const NAME_MAX := 200
const FOLDER_NAME_MAX := 80
## Deck visibili per cartella e nell'elenco piatto prima di "Show N more" (8 del sito).
const RUN_LIMIT := 8
const ROOT_RUN := "__root__"
const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

## Iniettabili (test, strumenti); se null, gli autoload. `shell` ha `open_deck` e `show_toast`.
var decks: Node = null
## Servizio dei cube (autoload `Cubes`, fase 4): la scheda "Cubes" usa lo stesso elenco.
var cubes: Node = null
var catalog: Node = null
var settings: Node = null
var shell: Node = null
var search_delay := SEARCH_DELAY

var _kind := "deck"
var _sort := "edited"
var _by_folder := true
var _view := "grid"
var _collapsed: Dictionary = {}
var _query := ""
var _hits: Dictionary = {}
var _hits_q := ""
var _hits_error := false
var _load_failed := false
var _rows: Array = []
var _tiles: Dictionary = {} # deck id -> DeckTile
var _folder_rows: Dictionary = {} # folder id -> PanelContainer
var _grids: Array[GridContainer] = []
## Toast con "Undo" ed errori, figlio della Shell: vive più della schermata.
var _notes: DeckToasts = null
var _cube_notes: DeckToasts = null
var _title: Label
var _import_button: Button
var _new_button: Button
## "Show N more" (`limits` del sito): id della cartella ("" i deck senza cartella) -> quanti se ne
## vedono; `_flat_limit` per l'elenco piatto (ricerca e "One list").
var _limits: Dictionary = {}
var _flat_limit := 0
var _menu_actions: Dictionary = {} # id della voce -> Callable
var _rename_target: Dictionary = {}
var _drag_over := ""
var _built := false

var _count: Label
var _kind_buttons: Dictionary = {}
var _search: LineEdit
var _view_buttons: Dictionary = {}
var _view_button: Button
var _library: VBoxContainer
var _root_drop: PanelContainer
var _status_box: VBoxContainer
var _status: Label
var _empty_new: Button
var _empty_import: Button
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _menu: PopupMenu
var _rename: AcceptDialog
var _rename_edit: LineEdit
var _io: ImportExportDialog
var _format_picker: FormatPicker
var _format_target := ""
var _art: PrintingPicker
var _cover_target := ""
var _search_timer: Timer
## Legalità dell'elenco: ultima risposta `{pending, verdicts}`, la sua chiave, letture con questa
## chiave.
var _legal_data: Dictionary = {}
var _legal_key := ""
var _legal_updates := 0
var _legal_busy := false
var _legal_again := false
var _legal_timer: Timer
var _list_loading := false


func _ready() -> void:
	decks = _autoload(decks, "Decks")
	cubes = _autoload(cubes, "Cubes")
	catalog = _autoload(catalog, "CardCatalog")
	settings = _autoload(settings, "Settings")
	# Si torna alla scheda lasciata (per esempio uscendo dall'editor di un cube).
	if settings != null and cubes != null and settings.get_value("deck_list", "kind") == "cube":
		_kind = "cube"
	_load_prefs()
	_build()
	if decks != null:
		decks.list_changed.connect(_on_list_changed)
		if decks.has_signal("formats_changed"):
			decks.formats_changed.connect(_render)
	_notes = DeckToasts.of(shell, decks)
	if cubes != null:
		if cubes.has_signal("list_changed"):
			cubes.list_changed.connect(_on_list_changed)
		_cube_notes = DeckToasts.of(shell, cubes, "CubeToasts")
	if catalog != null and catalog.has_signal("texture_ready"):
		catalog.texture_ready.connect(_on_texture_ready)
	_render()
	_reload()
	refresh_legality()
	_need_catalog()


func _autoload(v: Node, n: String) -> Node:
	if v != null:
		return v
	return get_node_or_null("/root/" + n)


## Come la `staleTime` del sito: l'elenco si rilegge solo se è più vecchio di 30 s.
func _reload() -> void:
	if _svc() == null or not _svc().has_method("load_list"):
		return
	var age: float = _svc().list_age() if _svc().has_method("list_age") else INF
	if age <= DECKS_STALE_SECS:
		return
	_list_loading = true
	var ok: bool = await _svc().load_list()
	if not is_instance_valid(self):
		return
	_list_loading = false
	_load_failed = not ok
	_render()
	refresh_legality()
	_need_catalog()


## I formati che l'elenco statico non conosce prendono il nome dal catalogo del server.
func _need_catalog() -> void:
	if _svc() != null and _svc().has_method("format_catalog") and _items().any(func(d: Deck) -> bool:
			return d.format_id != "" and not FormatChoices.is_static(d.format_id)):
		_svc().format_catalog()


## Lasciando Decks le eliminazioni in attesa partono subito, come lo smontaggio della pagina del
## sito (`DecksPage`: i `DELETE` in sospeso si eseguono all'uscita e su `pagehide`).
func before_leave() -> void:
	_close_popups()
	if _svc() != null and _svc().has_method("flush_pending_deletes"):
		_svc().flush_pending_deletes()


func _close_popups() -> void:
	for w in [_menu, _rename, _io, _format_picker, _art]:
		if w != null and w.visible:
			w.hide()


# --- preferenze ---------------------------------------------------------------------------------

func _pref(key: String, def: Variant) -> Variant:
	if settings == null:
		return def
	var v: Variant = settings.get_value(_pref_section(), key)
	return def if v == null or typeof(v) != typeof(def) else v


func _load_prefs() -> void:
	_sort = _pref("sort", "edited")
	if not _sort in SORTS:
		_sort = "edited"
	_by_folder = _pref("by_folder", true)
	_view = _pref("view", "grid")
	if not _view in ["grid", "list"]:
		_view = "grid"
	_collapsed.clear()
	for id in _pref("collapsed", []):
		if id is String:
			_collapsed[id] = true


func _save_pref(key: String, v: Variant) -> void:
	if settings != null:
		settings.set_value(_pref_section(), key, v)


# --- costruzione --------------------------------------------------------------------------------

func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	margin.add_child(col)

	# Intestazione (PageHeader del sito): titolo e azioni.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	col.add_child(head)
	var title := Label.new()
	_title = title
	title.text = tr("Your decks")
	title.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", INK)
	head.add_child(title)
	_count = Label.new()
	_count.add_theme_font_override("font", PlayScreen.inter(600))
	_count.add_theme_font_size_override("font_size", 15)
	_count.add_theme_color_override("font_color", DIM)
	_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_count)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	var nf := _text_button(tr("New folder"))
	nf.pressed.connect(func() -> void: new_folder(""))
	head.add_child(nf)
	var imp := PlayScreen.ghost_button(tr("Import"), 14, Vector2(16, 6))
	_import_button = imp
	imp.tooltip_text = tr("A list, or a Moxfield, Archidekt, MTGGoldfish or TappedOut link")
	imp.pressed.connect(_on_import)
	head.add_child(imp)
	var nd := PlayScreen.gold_button(tr("New deck").to_upper(), 14, Vector2(22, 8))
	_new_button = nd
	nd.pressed.connect(func() -> void: new_deck(""))
	head.add_child(nd)

	# Strumenti: Deck/Cube, ricerca, griglia/elenco, "View and sort".
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 12)
	col.add_child(tools)
	var kseg := _segment([["deck", tr("Decks")], ["cube", tr("Cubes")]], _kind_buttons, set_kind)
	tools.add_child(kseg)
	_search = LineEdit.new()
	_search.placeholder_text = tr("Search decks or a card in them")
	_search.tooltip_text = tr("Search your decks by name, format, folder or a card in them")
	_search.clear_button_enabled = true
	_search.custom_minimum_size = Vector2(320, 0)
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.size_flags_stretch_ratio = 0.6
	_search.add_theme_font_size_override("font_size", 14)
	_search.add_theme_stylebox_override("normal", _field_style(false))
	_search.add_theme_stylebox_override("focus", _field_style(true))
	_search.text_changed.connect(_on_query)
	tools.add_child(_search)
	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp2.size_flags_stretch_ratio = 0.4
	tools.add_child(sp2)
	tools.add_child(_segment([["grid", tr("Grid")], ["list", tr("List")]], _view_buttons, set_view))
	_view_button = PlayScreen.ghost_button("", 14, Vector2(16, 6))
	_view_button.tooltip_text = tr("View and sort")
	_view_button.pressed.connect(_open_view_menu)
	tools.add_child(_view_button)

	# Elenco.
	_library = VBoxContainer.new()
	_library.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_library.add_theme_constant_override("separation", 8)
	col.add_child(_library)
	_root_drop = PanelContainer.new()
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = Color(GOLD, 0.08)
	rsb.border_color = Color(GOLD, 0.7)
	rsb.set_border_width_all(1)
	rsb.set_corner_radius_all(8)
	rsb.content_margin_top = 8
	rsb.content_margin_bottom = 8
	_root_drop.add_theme_stylebox_override("panel", rsb)
	var rl := _label(tr("Drop here to take the deck out of its folder"), 13, GOLD2, 600)
	rl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_root_drop.add_child(rl)
	_root_drop.visible = false
	_root_drop.set_drag_forwarding(Callable(), _can_drop_root, _drop_root)
	_library.add_child(_root_drop)
	_status_box = VBoxContainer.new()
	_status_box.add_theme_constant_override("separation", 12)
	_library.add_child(_status_box)
	_status = _label("", 15, DIM)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_box.add_child(_status)
	var acts := HBoxContainer.new()
	acts.add_theme_constant_override("separation", 10)
	_status_box.add_child(acts)
	_empty_new = PlayScreen.ghost_button(tr("New deck"), 14, Vector2(16, 6))
	_empty_new.pressed.connect(func() -> void: new_deck(""))
	acts.add_child(_empty_new)
	_empty_import = PlayScreen.ghost_button(tr("Import"), 14, Vector2(16, 6))
	_empty_import.pressed.connect(_on_import)
	acts.add_child(_empty_import)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.resized.connect(_fit_grids)
	_library.add_child(_scroll)
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_right", 10)
	pad.add_theme_constant_override("margin_top", 4)
	pad.add_theme_constant_override("margin_bottom", 16)
	pad.add_theme_constant_override("margin_left", 4)
	_scroll.add_child(pad)
	_rows_box = VBoxContainer.new()
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 10)
	pad.add_child(_rows_box)


	_menu = PopupMenu.new()
	_style_menu(_menu)
	_menu.id_pressed.connect(_on_menu_id)
	add_child(_menu)

	_rename = AcceptDialog.new()
	_rename.ok_button_text = tr("Rename")
	_rename.add_cancel_button(tr("Cancel"))
	_rename_edit = LineEdit.new()
	_rename_edit.custom_minimum_size = Vector2(340, 0)
	_rename_edit.add_theme_font_size_override("font_size", 14)
	_rename_edit.text_submitted.connect(func(_t: String) -> void:
		_rename.hide()
		_apply_rename())
	_rename.add_child(_rename_edit)
	_rename.register_text_enter(_rename_edit)
	_rename.confirmed.connect(_apply_rename)
	add_child(_rename)

	_io = ImportExportDialog.new()
	_io.import_ready.connect(_on_import_ready)
	add_child(_io)
	_format_picker = FormatPicker.new()
	_format_picker.picked.connect(_on_format_picked)
	add_child(_format_picker)
	_art = PrintingPicker.new()
	_art.catalog = catalog
	_art.cover_picked.connect(func(cover: Variant) -> void:
		if _cover_target != "":
			set_deck_cover(_cover_target, cover))
	add_child(_art)
	_legal_timer = Timer.new()
	_legal_timer.one_shot = true
	_legal_timer.timeout.connect(func() -> void: refresh_legality(true))
	add_child(_legal_timer)

	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.timeout.connect(_search_cards)
	add_child(_search_timer)
	_built = true
	_sync_toolbar()


## Menu: fondo scuro, bordo oro, voce sotto il mouse in oro.
static func _style_menu(m: PopupMenu) -> void:
	m.add_theme_font_size_override("font_size", 14)
	m.add_theme_font_size_override("font_separator_size", 12)
	m.add_theme_color_override("font_separator_color", DIM)
	m.add_theme_color_override("font_color", INK)
	m.add_theme_color_override("font_hover_color", GOLD2)
	m.add_theme_color_override("font_disabled_color", Color(DIM, 0.7))
	m.add_theme_constant_override("v_separation", 8)
	m.add_theme_constant_override("item_start_padding", 10)
	m.add_theme_constant_override("item_end_padding", 14)
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("#1c150e")
	panel.border_color = Color(GOLD, 0.45)
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(10)
	panel.shadow_color = Color(0, 0, 0, 0.7)
	panel.shadow_size = 14
	for side in ["left", "right", "top", "bottom"]:
		panel.set("content_margin_" + side, 6)
	m.add_theme_stylebox_override("panel", panel)
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(GOLD, 0.16)
	hover.set_corner_radius_all(6)
	m.add_theme_stylebox_override("hover", hover)
	var sep := StyleBoxLine.new()
	sep.color = LINE
	sep.thickness = 1
	m.add_theme_stylebox_override("separator", sep)
	m.add_theme_stylebox_override("labeled_separator_left", sep)
	m.add_theme_stylebox_override("labeled_separator_right", sep)


func _label(text: String, size: int, color: Color, weight: int = 400) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _text_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", PlayScreen.inter(600))
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_color_override("font_color", GOLD2)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	return b


static func _field_style(focus: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.35)
	sb.border_color = Color(GOLD, 0.6) if focus else LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 16
	sb.content_margin_right = 12
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


## Controllo a segmenti (pillola con le voci): `items` `[[id, testo], …]`.
func _segment(items: Array, store: Dictionary, cb: Callable) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.3)
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	p.add_child(row)
	for it in items:
		var b := Button.new()
		b.text = it[1]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", PlayScreen.inter(600))
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", DIM)
		b.add_theme_color_override("font_hover_color", INK)
		b.add_theme_color_override("font_pressed_color", GOLD2)
		b.add_theme_color_override("font_hover_pressed_color", GOLD2)
		for st in ["normal", "hover", "pressed", "hover_pressed"]:
			var s := StyleBoxFlat.new()
			s.bg_color = Color(GOLD, 0.2) if st.contains("pressed") else Color(1, 1, 1, 0.05 if st == "hover" else 0.0)
			s.set_corner_radius_all(999)
			s.content_margin_left = 14
			s.content_margin_right = 14
			s.content_margin_top = 4
			s.content_margin_bottom = 4
			b.add_theme_stylebox_override(st, s)
		var id: String = it[0]
		b.pressed.connect(func() -> void: cb.call(id))
		store[id] = b
		row.add_child(b)
	return p


func _sync_toolbar() -> void:
	for k in _kind_buttons:
		(_kind_buttons[k] as Button).set_pressed_no_signal(k == _kind)
	for k in _view_buttons:
		(_view_buttons[k] as Button).set_pressed_no_signal(k == _view)
	var nd: int = decks.decks.size() if decks != null else 0
	var nc: int = cubes.decks.size() if cubes != null and cubes.get("decks") != null else 0
	(_kind_buttons["deck"] as Button).text = "%s  %d" % [tr("Decks"), nd]
	(_kind_buttons["cube"] as Button).text = "%s  %d" % [tr("Cubes"), nc]
	var cube := _kind == "cube"
	_count.text = str(nc if cube else nd)
	_view_button.text = (tr("In folders") if _by_folder else tr("One list")) + " · " + tr(SORT_LABELS[_sort]) + " ▾"
	_title.text = tr("Your cubes") if cube else tr("Your decks")
	_search.placeholder_text = tr("Search cubes or a card in them") if cube else tr("Search decks or a card in them")
	_import_button.text = tr("Import from Cube Cobra") if cube else tr("Import")
	_import_button.tooltip_text = "" if cube else tr("A list, or a Moxfield, Archidekt, MTGGoldfish or TappedOut link")
	_new_button.text = (tr("New cube") if cube else tr("New deck")).to_upper()
	_empty_new.text = tr("New cube") if cube else tr("New deck")
	_empty_import.text = tr("Import from Cube Cobra") if cube else tr("Import")
	_library.visible = true


# --- comandi pubblici (anche per i test) --------------------------------------------------------

func set_kind(kind: String) -> void:
	var k := "cube" if kind == "cube" else "deck"
	if k == _kind:
		_sync_toolbar()
		return
	_kind = k
	if settings != null:
		settings.set_value("deck_list", "kind", k)
	_flat_limit = 0
	_query = ""
	_hits = {}
	_hits_q = ""
	if _search != null:
		_search.text = ""
	_load_prefs()
	_render()
	_reload()
	if k == "deck":
		refresh_legality(true)


## Servizio della scheda aperta: `Decks` o `Cubes`.
func _svc() -> Node:
	return cubes if _kind == "cube" else decks


func _pref_section() -> String:
	return "cubes" if _kind == "cube" else "decks"


## Toast della libreria aperta (deck o cube).
func _toasts() -> DeckToasts:
	return _cube_notes if _kind == "cube" else _notes


func title_text() -> String:
	return _title.text


func set_view(v: String) -> void:
	if not v in ["grid", "list"]:
		return
	_view = v
	_save_pref("view", v)
	_sync_toolbar()
	_render()


func set_sort(s: String) -> void:
	if not s in SORTS:
		return
	_sort = s
	_save_pref("sort", s)
	_sync_toolbar()
	_render()


func set_by_folder(on: bool) -> void:
	_by_folder = on
	_flat_limit = 0
	_save_pref("by_folder", on)
	_sync_toolbar()
	_render()


func set_query(q: String) -> void:
	_search.text = q
	_on_query(q)


func toggle_folder(id: String) -> void:
	if _collapsed.has(id):
		_collapsed.erase(id)
	else:
		_collapsed[id] = true
	_save_pref("collapsed", _collapsed.keys())
	_render()


# --- accesso (test, strumenti) ------------------------------------------------------------------

func shown_rows() -> Array:
	return _rows


func shown_deck_ids() -> Array:
	var out := []
	for r in _rows:
		if r["type"] == "item":
			out.append(r["deck"].id)
	return out


func tile(id: String) -> DeckTile:
	return _tiles.get(id)


func folder_row(id: String) -> Control:
	return _folder_rows.get(id)


func search_field() -> LineEdit:
	return _search


func view_button() -> Button:
	return _view_button


func kind_button(kind: String) -> Button:
	return _kind_buttons.get(kind)


func view_mode_button(v: String) -> Button:
	return _view_buttons.get(v)


func library() -> Control:
	return _library


func count_text() -> String:
	return _count.text


## Testo di stato (caricamento, elenco vuoto, nessun risultato), "" se si vedono i deck.
func status_text() -> String:
	return _status.text if _status_box.visible else ""


func empty_new_button() -> Button:
	return _empty_new


func menu() -> PopupMenu:
	return _menu


func rename_dialog() -> AcceptDialog:
	return _rename


func io_dialog() -> ImportExportDialog:
	return _io


func format_picker() -> FormatPicker:
	return _format_picker


func art_picker() -> PrintingPicker:
	return _art


## Voci del menu (senza separatori e intestazioni).
func menu_labels() -> Array:
	var out := []
	for i in _menu.item_count:
		if not _menu.is_item_separator(i):
			out.append(_menu.get_item_text(i))
	return out


## Apre il menu "View and sort" e ne dà le voci.
func view_menu_labels() -> Array:
	_open_view_menu()
	return menu_labels()


func deck_menu_labels(id: String) -> Array:
	open_deck_menu(id, Vector2(100, 100))
	return menu_labels()


func move_menu_labels(id: String) -> Array:
	_open_move_menu(id, Vector2(100, 100))
	return menu_labels()


func folder_menu_labels(id: String) -> Array:
	open_folder_menu(id, Vector2(100, 100))
	return menu_labels()


## Sceglie la voce `text` del menu aperto, come un clic.
func choose_menu(text: String) -> bool:
	for i in _menu.item_count:
		if _menu.get_item_text(i) == text and not _menu.is_item_separator(i):
			_menu.hide()
			_on_menu_id(_menu.get_item_id(i))
			return true
	return false


# --- righe (`He` di DecksPage) ------------------------------------------------------------------

## Righe dell'elenco come il sito. `o`: `{sort, by_folder, query, hits (id -> carte, o null),
## collapsed (id -> true), limits (id della cartella o `ROOT_RUN` -> quanti), flat_limit}`. Voci:
## `{type: "item", deck, depth, path, hits}`,
## `{type: "folder", folder, depth, open, count, last, peek: Array[Deck]}`,
## `{type: "empty", folder_id, depth}`, `{type: "more", run, more, folder_name, depth}` ("Show N
## more [in X]"), `{type: "fewer", run, depth}`. Restituisce `{rows, matched, shown}`.
static func build_rows(items: Array, folders: Array, o: Dictionary) -> Dictionary:
	var q := str(o.get("query", "")).strip_edges()
	var sort: String = o.get("sort", "edited")
	var hits: Variant = o.get("hits")
	var collapsed: Dictionary = o.get("collapsed", {})
	var limits: Dictionary = o.get("limits", {})
	var known := {}
	for f in folders:
		known[f["id"]] = true
	var list: Array = []
	for d in items:
		var e: Deck = d
		list.append({"deck": e, "folder": e.folder_id if known.has(e.folder_id) else ""})
	var rows: Array = []
	if q != "" or not o.get("by_folder", true):
		var matched: Array = []
		for e in list:
			var path := folder_path(e["folder"], folders)
			var d: Deck = e["deck"]
			var hay := " ".join([d.name, Formats.deck_label(d.format, d.format_id), path]).to_lower()
			var hit := hits is Dictionary and q != "" and (hits as Dictionary).has(d.id)
			if q == "" or hay.contains(q.to_lower()) or hit:
				matched.append(e)
		var shown_n := mini(matched.size(), maxi(RUN_LIMIT, int(o.get("flat_limit", 0))))
		for e in sort_items(matched, sort).slice(0, shown_n):
			var d: Deck = e["deck"]
			var h: Array = (hits as Dictionary).get(d.id, []) if hits is Dictionary and q != "" else []
			rows.append({"type": "item", "deck": d, "depth": 0, "path": folder_path(e["folder"], folders),
				"hits": h})
		return {"rows": rows, "matched": matched.size(), "shown": shown_n}
	var tree := folder_tree(folders)
	var own := func(fid: String) -> Array:
		return sort_items(list.filter(func(e: Dictionary) -> bool: return e["folder"] == fid), sort)
	# Una "corsa" di deck della stessa cartella: i primi `limits[run]` (almeno 8), poi "Show N more
	# [in X]" oppure, se ne ha mostrati più di 8, "Show fewer" (`s` di `He`).
	var run := func(key: String, entries: Array, depth: int, fname: String) -> void:
		var lim := maxi(RUN_LIMIT, int(limits.get(key, 0)))
		for e in entries.slice(0, lim):
			rows.append({"type": "item", "deck": e["deck"], "depth": depth, "path": "", "hits": []})
		var rest := entries.size() - mini(lim, entries.size())
		if rest > 0:
			rows.append({"type": "more", "run": key, "more": mini(RUN_LIMIT, rest), "folder_name": fname,
				"depth": depth})
		elif entries.size() > RUN_LIMIT and lim > RUN_LIMIT:
			rows.append({"type": "fewer", "run": key, "depth": depth})
	run.call(ROOT_RUN, own.call(""), 0, "")
	var visit := func(f: Dictionary, depth: int, self_ref: Callable) -> void:
		var sub := subtree(f["id"], tree)
		var inside := list.filter(func(e: Dictionary) -> bool: return sub.has(e["folder"]))
		var by_edit := sort_items(inside, "edited")
		var open := not collapsed.has(f["id"])
		var peek: Array = []
		if not open:
			for e in by_edit.slice(0, 5):
				peek.append(e["deck"])
		rows.append({"type": "folder", "folder": f, "depth": depth, "open": open, "count": inside.size(),
			"last": by_edit[0]["deck"].updated_at if not by_edit.is_empty() else "", "peek": peek})
		if not open:
			return
		var mine: Array = own.call(f["id"])
		run.call(f["id"], mine, depth + 1, f["name"])
		var kids: Array = tree.get(f["id"], [])
		for c in kids:
			self_ref.call(c, depth + 1, self_ref)
		if mine.is_empty() and kids.is_empty():
			rows.append({"type": "empty", "folder_id": f["id"], "depth": depth + 1})
	for f in tree.get("", []):
		visit.call(f, 0, visit)
	return {"rows": rows, "matched": list.size(), "shown": list.size()}


## Ordina le voci `{deck, folder}` (`Ie` del sito): "manual" lascia l'ordine del server.
static func sort_items(list: Array, sort: String) -> Array:
	var out := list.duplicate()
	if sort == "manual":
		return out
	var edited := func(a: Dictionary, b: Dictionary) -> int:
		var x: String = a["deck"].updated_at
		var y: String = b["deck"].updated_at
		return 0 if x == y else (-1 if x > y else 1)
	var cmp: Callable
	match sort:
		"name":
			cmp = func(a: Dictionary, b: Dictionary) -> bool:
				var c: int = (a["deck"].name as String).nocasecmp_to(b["deck"].name)
				return c < 0 if c != 0 else edited.call(a, b) < 0
		"format":
			cmp = func(a: Dictionary, b: Dictionary) -> bool:
				var x := Formats.deck_label(a["deck"].format, a["deck"].format_id)
				var y := Formats.deck_label(b["deck"].format, b["deck"].format_id)
				if (x == "") != (y == ""):
					return y == ""
				var c := x.nocasecmp_to(y)
				return c < 0 if c != 0 else edited.call(a, b) < 0
		_:
			cmp = func(a: Dictionary, b: Dictionary) -> bool: return edited.call(a, b) < 0
	# Ordinamento stabile (come `Array.sort` di JavaScript): inserzione.
	for i in range(1, out.size()):
		var e: Variant = out[i]
		var j := i - 1
		while j >= 0 and cmp.call(e, out[j]):
			out[j + 1] = out[j]
			j -= 1
		out[j + 1] = e
	return out


## Cartelle per genitore (`Re` del sito): "" = in cima. Un genitore sconosciuto o un ciclo
## portano la cartella in cima.
static func folder_tree(folders: Array) -> Dictionary:
	var known := {}
	for f in folders:
		known[f["id"]] = true
	var tree := {"": []}
	for f in folders:
		var p: String = f["parent_id"]
		var key := p if p != "" and p != f["id"] and known.has(p) else ""
		if not tree.has(key):
			tree[key] = []
		tree[key].append(f)
	var seen := {}
	var walk := func(id: String, me: Callable) -> void:
		for c in tree.get(id, []):
			if not seen.has(c["id"]):
				seen[c["id"]] = true
				me.call(c["id"], me)
	walk.call("", walk)
	for f in folders:
		if not seen.has(f["id"]):
			for k in tree:
				tree[k].erase(f)
			tree[""].append(f)
			seen[f["id"]] = true
			walk.call(f["id"], walk)
	return tree


## La cartella e tutte quelle dentro (id -> true).
static func subtree(id: String, tree: Dictionary) -> Dictionary:
	var out := {id: true}
	var stack := [id]
	while not stack.is_empty():
		var cur: String = stack.pop_back()
		for c in tree.get(cur, []):
			if not out.has(c["id"]):
				out[c["id"]] = true
				stack.append(c["id"])
	return out


## Percorso "Pauper / Testing" della cartella (`Be` del sito), "" senza cartella.
static func folder_path(id: String, folders: Array) -> String:
	if id == "":
		return ""
	var by := {}
	for f in folders:
		by[f["id"]] = f
	var parts: Array = []
	var seen := {}
	var cur: Variant = by.get(id)
	while cur != null and not seen.has(cur["id"]):
		seen[cur["id"]] = true
		parts.push_front(cur["name"])
		cur = by.get(cur["parent_id"]) if cur["parent_id"] != "" else null
	return " / ".join(parts)


## Data come il sito (`Ye`): "Dec 29", con l'anno se non è quello corrente ("Dec 29, 2025").
static func short_date(iso: String, now_unix: float = -1.0) -> String:
	var t := NowPanel.iso_to_unix(iso)
	if t <= 0.0:
		return ""
	var bias := float(Time.get_time_zone_from_system().get("bias", 0)) * 60.0
	var d := Time.get_datetime_dict_from_unix_time(int(t + bias))
	var now := Time.get_datetime_dict_from_unix_time(int((Time.get_unix_time_from_system() if now_unix < 0 else now_unix) + bias))
	var s := "%s %d" % [TranslationServer.translate(MONTHS[int(d["month"]) - 1]), int(d["day"])]
	return s if d["year"] == now["year"] else "%s, %d" % [s, int(d["year"])]


# --- disegno ------------------------------------------------------------------------------------

func _items() -> Array:
	return _svc().decks if _svc() != null else []


func _folders() -> Array:
	return _svc().folders if _svc() != null and _svc().get("folders") != null else []


func _render() -> void:
	if not _built:
		return
	_sync_toolbar()
	var q := _query.strip_edges()
	var built := build_rows(_items(), _folders(), {"sort": _sort, "by_folder": _by_folder, "query": q,
		"hits": _hits if _hits_q == q else null, "collapsed": _collapsed, "limits": _limits,
		"flat_limit": _flat_limit})
	_rows = built["rows"]
	var flat := q != "" or not _by_folder
	# Le righe vecchie restano nell'albero, nascoste, fino alla fine del frame: una può essere il
	# bottone che ha chiamato questo disegno.
	for c in _rows_box.get_children():
		if not c.is_queued_for_deletion():
			c.visible = false
			c.queue_free()
	_tiles.clear()
	_folder_rows.clear()
	_grids.clear()
	# Stato: caricamento, errore, nessun deck, nessun risultato.
	var status := ""
	var empty := _items().is_empty() and _folders().is_empty()
	var loaded: bool = _svc() == null or _svc().get("loaded_at") == null or float(_svc().get("loaded_at")) >= 0.0
	var cube := _kind == "cube"
	if _load_failed and empty:
		status = tr("Your cubes could not be loaded.") if cube else tr("Your decks could not be loaded.")
	elif empty and not loaded:
		status = tr("Reading your cubes…") if cube else tr("Reading your decks…")
	elif empty and cube:
		status = tr("No cubes yet.") + " " + tr("Start one card by card, paste a list, or bring one from Cube Cobra.")
	elif empty:
		status = tr("No decks yet.") + " " + tr("Start one, or import a list or a link.")
	elif q != "" and built["matched"] == 0:
		if _hits_q != q and q.length() >= SEARCH_MIN:
			status = tr("Searching inside your decks…")
		elif _hits_error and _hits_q == q:
			status = tr("No deck is called “%s”, and the search inside your decks did not answer. Try again in a moment.") % q
		else:
			status = tr("No deck or card matches “%s”.") % q
	_status.text = status
	_status_box.visible = status != ""
	_empty_new.get_parent().visible = empty and loaded and not _load_failed
	_status.add_theme_color_override("font_color", RED if _load_failed and empty else DIM)
	# Righe: le voci consecutive alla stessa profondità stanno in una griglia (o in un elenco).
	var group: Container = null
	var group_depth := -1
	# Elenco piatto con più di 8 deck: "N of M decks" (o "matching"), come il sito.
	if flat and int(built["matched"]) > RUN_LIMIT:
		var tally := _label(tr("%d of %d matching") % [built["shown"], built["matched"]] if q != "" \
				else tr("%d of %d decks") % [built["shown"], built["matched"]], 13, DIM)
		_rows_box.add_child(tally)
	for r in _rows:
		match r["type"]:
			"item":
				if group == null or group_depth != r["depth"]:
					group = _new_group(r["depth"])
					group_depth = r["depth"]
				var t := _make_tile(r)
				group.add_child(t)
			"folder":
				group = null
				_rows_box.add_child(_indent(_folder_header(r), r["depth"]))
			"empty":
				group = null
				_rows_box.add_child(_indent(_empty_row(r["folder_id"]), r["depth"]))
			"more":
				group = null
				var text := tr("Show %d more in %s") % [r["more"], r["folder_name"]] if r["folder_name"] != "" \
						else tr("Show %d more") % r["more"]
				_rows_box.add_child(_indent(_more_button(text, show_more.bind(r["run"])), r["depth"]))
			"fewer":
				group = null
				_rows_box.add_child(_indent(_more_button(tr("Show fewer"), show_fewer.bind(r["run"])), r["depth"]))
	if flat and int(built["matched"]) > int(built["shown"]):
		_rows_box.add_child(_more_button(tr("Show %d more") % mini(RUN_LIMIT, int(built["matched"]) - int(built["shown"])),
				show_more.bind("")))
	elif flat and _flat_limit > RUN_LIMIT and int(built["matched"]) > RUN_LIMIT:
		_rows_box.add_child(_more_button(tr("Show fewer"), show_fewer.bind("")))
	_fit_grids()


func _more_button(text: String, cb: Callable) -> Control:
	var row := HBoxContainer.new()
	var b := _text_button(text)
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(cb)
	row.add_child(b)
	return row


## "Show N more": 8 deck in più nella cartella `run` (`ROOT_RUN` per quelli senza cartella), o
## nell'elenco piatto con `run` "".
func show_more(run: String) -> void:
	if run == "":
		_flat_limit = maxi(RUN_LIMIT, _flat_limit) + RUN_LIMIT
	else:
		_limits[run] = maxi(RUN_LIMIT, int(_limits.get(run, 0))) + RUN_LIMIT
	_render()


func show_fewer(run: String) -> void:
	if run == "":
		_flat_limit = 0
	else:
		_limits[run] = 0
	_render()


func _indent(c: Control, depth: int) -> Control:
	if depth <= 0:
		return c
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", INDENT * depth)
	m.add_child(c)
	return m


func _new_group(depth: int) -> Container:
	var g: Container
	if _view == "grid":
		var gc := GridContainer.new()
		gc.add_theme_constant_override("h_separation", GRID_GAP)
		gc.add_theme_constant_override("v_separation", GRID_GAP)
		gc.set_meta("depth", depth)
		_grids.append(gc)
		g = gc
	else:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 4)
		g = v
	_rows_box.add_child(_indent(g, depth))
	return g


func _fit_grids() -> void:
	# Stesso numero di colonne a ogni profondità (le tessere rientrate sono appena più strette).
	var w := _scroll.size.x - 16.0
	for g in _grids:
		if not is_instance_valid(g):
			continue
		var avail := w
		# Le tessere si allargano da sole (SIZE_EXPAND_FILL): qui solo il numero di colonne, mai una
		# larghezza minima che allargherebbe lo scroll (e questo ciclo).
		g.columns = clampi(int(floor((avail + GRID_GAP) / (TILE_MIN_W + GRID_GAP))), 1, 8)


func _make_tile(r: Dictionary) -> DeckTile:
	var d: Deck = r["deck"]
	var t := DeckTile.new(_view)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _view == "grid":
		t.custom_minimum_size.x = TILE_MIN_W * 0.6
	var sub: Array = []
	if r["path"] != "":
		sub.append(r["path"])
	if not (r["hits"] as Array).is_empty():
		sub.append(tr("has %s") % ", ".join(r["hits"]))
	var fl := _format_label(d)
	if _kind == "cube":
		fl = "From Cube Cobra" if str(d.raw.get("source", "")) == "cubecobra" else "Cube"
	t.setup(d, {"format_label": fl, "sub": " · ".join(sub),
		"date": short_date(d.updated_at), "not_legal": not_legal(d.id)})
	t.issues_requested.connect(open_issues)
	t.set_cover(_cover_tex(d.cover))
	t.open_requested.connect(_open)
	t.menu_requested.connect(open_deck_menu)
	if _sort == "manual" and _by_folder and _query.strip_edges() == "":
		t.set_drag_forwarding(Callable(), _can_drop_on_tile.bind(d.id), _drop_on_tile.bind(d.id))
	_tiles[d.id] = t
	return t


func _cover_tex(card_name: String) -> Texture2D:
	if catalog == null or card_name == "":
		return null
	var tex: Texture2D = catalog.texture(card_name, "artCrop")
	return tex


func _on_texture_ready(card_name: String, size: String) -> void:
	if size != "artCrop":
		return
	for id in _tiles:
		var t: DeckTile = _tiles[id]
		if is_instance_valid(t) and t.cover_name == card_name:
			t.set_cover(_cover_tex(card_name))
	for fid in _folder_rows:
		var row: Control = _folder_rows[fid]
		if is_instance_valid(row):
			for tr_ in row.find_children("peek*", "TextureRect", true, false):
				if tr_.get_meta("card", "") == card_name:
					(tr_ as TextureRect).texture = _cover_tex(card_name)


func _folder_header(r: Dictionary) -> Control:
	var f: Dictionary = r["folder"]
	var id: String = f["id"]
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _folder_style(false))
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.set_drag_forwarding(Callable(), _can_drop_folder.bind(id), _drop_folder.bind(id))
	p.gui_input.connect(func(ev: InputEvent) -> void:
		var mb := ev as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			open_folder_menu(id, p.get_global_mouse_position()))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	p.add_child(row)
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.text = str(f["name"])
	b.icon = null
	b.tooltip_text = "%s, %d %s" % [f["name"], r["count"], tr("deck") if r["count"] == 1 else tr("decks")]
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_override("font", PlayScreen.inter(700))
	b.add_theme_font_size_override("font_size", 15)
	b.add_theme_color_override("font_color", GOLD2 if r["open"] else INK)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.pressed.connect(toggle_folder.bind(id))
	var ic := FolderIcon.new(r["open"], GOLD2 if r["open"] else DIM)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(ic)
	row.add_child(b)
	var n := _label(str(r["count"]), 12, DIM, 700)
	var nsb := StyleBoxFlat.new()
	nsb.bg_color = Color(1, 1, 1, 0.08)
	nsb.set_corner_radius_all(999)
	nsb.content_margin_left = 8
	nsb.content_margin_right = 8
	n.add_theme_stylebox_override("normal", nsb)
	n.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(n)
	var i := 0
	for d in r["peek"]:
		var c := TextureRect.new()
		c.name = "peek%d" % i
		i += 1
		c.custom_minimum_size = Vector2(44, 28)
		c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		c.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		c.set_meta("card", (d as Deck).cover)
		c.texture = _cover_tex((d as Deck).cover)
		c.tooltip_text = (d as Deck).name
		c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(c)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(sp)
	var date := _label(short_date(r["last"]), 13, DIM)
	date.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(date)
	var dots := Button.new()
	dots.text = "···"
	dots.flat = true
	dots.focus_mode = Control.FOCUS_NONE
	dots.tooltip_text = tr("More for folder %s") % f["name"]
	dots.add_theme_font_size_override("font_size", 16)
	dots.add_theme_color_override("font_color", DIM)
	dots.add_theme_color_override("font_hover_color", GOLD2)
	dots.pressed.connect(func() -> void:
		open_folder_menu(id, dots.get_global_rect().position + Vector2(0, dots.size.y)))
	row.add_child(dots)
	_folder_rows[id] = p
	return p


func _folder_style(drop: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(GOLD, 0.1) if drop else Color(0.078, 0.059, 0.039, 0.6)
	sb.border_color = GOLD if drop else LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


func _empty_row(folder_id: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.add_child(_label(tr("Empty. Drag a deck here, or") + " ", 13, DIM))
	var b := _text_button(tr("start one"))
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(func() -> void: new_deck(folder_id))
	row.add_child(b)
	row.add_child(_label(".", 13, DIM))
	return row


# --- eventi -------------------------------------------------------------------------------------

func _on_list_changed() -> void:
	_render()
	refresh_legality()


func _on_query(text: String) -> void:
	_query = text
	_flat_limit = 0
	var q := text.strip_edges()
	_search_timer.stop()
	if q.length() >= SEARCH_MIN:
		_search_timer.start(maxf(0.01, search_delay))
	_render()


func _search_cards() -> void:
	var q := _query.strip_edges()
	if q.length() < SEARCH_MIN or _svc() == null or not _svc().has_method("search_cards"):
		return
	var res: Variant = await _svc().search_cards(q)
	if not is_instance_valid(self) or _query.strip_edges() != q:
		return
	_hits_q = q
	_hits_error = res == null
	_hits = res if res is Dictionary else {}
	_render()


func _open(id: String) -> void:
	if _kind == "cube":
		if shell != null and shell.has_method("open_cube"):
			shell.open_cube(id)
	elif shell != null and shell.has_method("open_deck"):
		shell.open_deck(id)


## "Show the issues" / "!": l'editor con l'elenco dei problemi aperto (`?issues=1` del sito).
func open_issues(id: String) -> void:
	if shell != null and shell.has_method("open_deck"):
		shell.open_deck(id, {"issues": true})


func _on_import() -> void:
	if _kind == "cube":
		open_cube_import()
		return
	_io.open_import()


## "Import from Cube Cobra" della scheda Cubes: il cube letto diventa un cube nuovo (come il
## sito: `POST /api/cubes` con nome, descrizione, carte e provenienza) e si apre l'editor.
func open_cube_import() -> void:
	_io.cube_importer = cubes
	if not _io.cubecobra_ready.is_connected(_on_cubecobra_ready):
		_io.cubecobra_ready.connect(_on_cubecobra_ready)
	_io.open_cubecobra(-1)


func _on_cubecobra_ready(cube: Dictionary) -> void:
	if cubes == null:
		return
	var id: String = await cubes.create_cube_from(cube, "")
	if not is_instance_valid(self):
		return
	if id == "":
		_toast(tr("The cube could not be made."))
		return
	var n := 0
	for c in cube.get("cards", []):
		n += int(c.get("count", 1)) if c is Dictionary else 0
	_toast(tr("Imported %d cards from Cube Cobra.") % n)
	if shell != null and shell.has_method("open_cube"):
		shell.open_cube(id)


## Import dall'elenco: un deck nuovo con la lista letta, poi l'editor (`xe` del sito: nome della
## lista o "Untitled", commander se ha comandanti). Il `POST` parte una volta; un errore resta nel
## dialogo.
func _on_import_ready(p: Dictionary) -> void:
	if _svc() == null:
		_io.fail(tr("Not connected to Endstep yet."))
		return
	var d := Deck.new()
	var n := str(p.get("name", "")).strip_edges()
	d.name = (n if n != "" else "Untitled").left(NAME_MAX)
	d.format = "commander" if not (p["commanders"] as Array).is_empty() else "constructed"
	d.main.assign(p["main"])
	d.sideboard.assign(p["sideboard"])
	d.commanders.assign(p["commanders"])
	d.companion = str(p.get("companion", ""))
	d.card_count = d.count("main") + d.commanders.size()
	_create_then(decks, d, _on_import_created)


## `Decks.create` fuori dall'istanza: se l'elenco si libera prima, la risposta si scarta (il deck
## resta creato, nell'elenco).
static func _create_then(dk: Node, d: Deck, done: Callable) -> void:
	var id: String = await dk.create(d)
	if done.is_valid():
		done.call(id)


func _on_import_created(id: String) -> void:
	if id == "":
		var err := str(_svc().get("last_error")) if _svc().get("last_error") != null else ""
		_io.fail(err if err != "" else tr("The deck did not bind. Try again."))
		return
	_io.finish()
	_open(id)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		var data: Variant = get_viewport().gui_get_drag_data()
		if data is Dictionary and data.has("deck_id"):
			var d := _find(data["deck_id"])
			_root_drop.visible = d != null and d.folder_id != "" and _kind == "deck"
	elif what == NOTIFICATION_DRAG_END:
		if _root_drop != null:
			_root_drop.visible = false
		_set_drag_over("")


# --- trascinamento ------------------------------------------------------------------------------

func _set_drag_over(id: String) -> void:
	if id == _drag_over:
		return
	var old: Control = _folder_rows.get(_drag_over)
	if old != null and is_instance_valid(old):
		old.add_theme_stylebox_override("panel", _folder_style(false))
	_drag_over = id
	var now: Control = _folder_rows.get(id)
	if now != null and is_instance_valid(now):
		now.add_theme_stylebox_override("panel", _folder_style(true))


func _can_drop_folder(_at: Vector2, data: Variant, folder_id: String) -> bool:
	var ok: bool = data is Dictionary and data.has("deck_id") and _find(data["deck_id"]) != null \
			and _find(data["deck_id"]).folder_id != folder_id
	_set_drag_over(folder_id if ok else "")
	return ok


func _drop_folder(_at: Vector2, data: Variant, folder_id: String) -> void:
	_set_drag_over("")
	move_deck(data["deck_id"], folder_id)


func _can_drop_root(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.has("deck_id") and _find(data["deck_id"]) != null \
			and _find(data["deck_id"]).folder_id != ""


func _drop_root(_at: Vector2, data: Variant) -> void:
	move_deck(data["deck_id"], "")


func _can_drop_on_tile(_at: Vector2, data: Variant, target: String) -> bool:
	if not (data is Dictionary and data.has("deck_id")) or data["deck_id"] == target:
		return false
	var a := _find(data["deck_id"])
	var b := _find(target)
	return a != null and b != null


## Su un deck della stessa cartella con "Your order" riordina; su uno di un'altra cartella sposta.
func _drop_on_tile(_at: Vector2, data: Variant, target: String) -> void:
	var a := _find(data["deck_id"])
	var b := _find(target)
	if a == null or b == null:
		return
	if a.folder_id != b.folder_id:
		move_deck(a.id, b.folder_id)
		return
	var ids := _folder_order(a.folder_id)
	ids.erase(a.id)
	ids.insert(ids.find(b.id) + (1 if _order_index(a.id) < _order_index(b.id) else 0), a.id)
	_reorder(a, ids)


func _folder_order(folder_id: String) -> Array:
	var known := {}
	for f in _folders():
		known[f["id"]] = true
	var out := []
	for d in _items():
		var fid: String = d.folder_id if known.has(d.folder_id) else ""
		if fid == folder_id:
			out.append(d.id)
	return out


func _order_index(id: String) -> int:
	for i in _items().size():
		if _items()[i].id == id:
			return i
	return -1


# --- menu ---------------------------------------------------------------------------------------

func _menu_start() -> void:
	_menu.clear()
	_menu_actions.clear()


func _menu_item(text: String, action: Callable, checked: int = -1) -> void:
	var id := _menu_actions.size()
	if checked >= 0:
		_menu.add_radio_check_item(text, id)
		_menu.set_item_checked(_menu.get_item_index(id), checked == 1)
	else:
		_menu.add_item(text, id)
	_menu_actions[id] = action


func _menu_head(text: String) -> void:
	_menu.add_separator(text)


func _menu_show(at: Vector2) -> void:
	_menu.reset_size()
	var pos := Vector2i(at)
	if is_inside_tree():
		var vs := get_viewport_rect().size
		pos.x = clampi(pos.x, 0, maxi(0, int(vs.x) - _menu.size.x))
		pos.y = clampi(pos.y, 0, maxi(0, int(vs.y) - _menu.size.y))
		_menu.popup(Rect2i(pos, Vector2i.ZERO))


func _on_menu_id(id: int) -> void:
	var a: Variant = _menu_actions.get(id)
	if a is Callable and (a as Callable).is_valid():
		(a as Callable).call()


func _open_view_menu() -> void:
	_menu_start()
	_menu_head(tr("Show"))
	_menu_item(tr("In folders"), set_by_folder.bind(true), 1 if _by_folder else 0)
	_menu_item(tr("One list"), set_by_folder.bind(false), 0 if _by_folder else 1)
	_menu.set_item_tooltip(_menu.item_count - 1, tr("Every deck, its folder named on each"))
	_menu_head(tr("Sort"))
	for s in SORTS:
		_menu_item(tr(SORT_LABELS[s]), set_sort.bind(s), 1 if _sort == s else 0)
		if s == "manual":
			_menu.set_item_tooltip(_menu.item_count - 1, tr("Drag to reorder inside a folder"))
	if _by_folder:
		_menu.add_separator()
		_menu_item(tr("New folder"), func() -> void: new_folder(""))
		_menu_item(tr("Open all folders"), _set_all_folders.bind(true))
		_menu_item(tr("Close all folders"), _set_all_folders.bind(false))
	var r := _view_button.get_global_rect()
	_menu_show(Vector2(r.end.x - 230, r.end.y + 4))


func _set_all_folders(open: bool) -> void:
	_collapsed.clear()
	if not open:
		for f in _folders():
			_collapsed[f["id"]] = true
	_save_pref("collapsed", _collapsed.keys())
	_render()


func open_deck_menu(id: String, at: Vector2) -> void:
	var d := _find(id)
	if d == null:
		return
	if _kind == "cube":
		_open_cube_menu(d, at)
		return
	_menu_start()
	_menu_head(d.name)
	var bad := not_legal(id)
	if bad > 0:
		_menu_item(tr("Show the issues"), open_issues.bind(id))
		_menu.add_item(tr("Not legal in %s · %s") % [tr(_format_label(d)),
			tr("1 issue") if bad == 1 else tr("%d issues") % bad])
		_menu.set_item_disabled(_menu.item_count - 1, true)
		_menu.add_separator()
	_menu_item(tr("Open"), _open.bind(id))
	_menu_item(tr("Rename"), _ask_rename.bind("deck", id))
	_menu_item(tr("Set format…"), func() -> void: _open_format_menu(id, at))
	if d.format_id != "":
		_menu_item(tr("No format"), set_deck_format.bind(id, d.format, ""))
		_menu.set_item_tooltip(_menu.item_count - 1, tr("Clear the format tag"))
	_menu_item(tr("Change cover"), func() -> void: _open_cover_menu(id, at))
	_menu_item(tr("Move to…"), func() -> void: _open_move_menu(id, at))
	if _sort == "manual" and _by_folder and _query.strip_edges() == "":
		var ids := _folder_order(_folder_of(d))
		var i := ids.find(id)
		if i > 0:
			_menu_item(tr("Move up"), _move_step.bind(id, -1))
		if i >= 0 and i < ids.size() - 1:
			_menu_item(tr("Move down"), _move_step.bind(id, 1))
	_menu_item(tr("Duplicate"), duplicate_deck.bind(id))
	_menu_item(tr("Export"), export_deck.bind(id))
	_menu.add_separator()
	_menu_item(tr("Delete"), delete_deck.bind(id))
	_menu_show(at)


## Menu di un cube: Open, Rename, Move to…, ordine manuale, "Open a draft", Delete cube.
func _open_cube_menu(d: Deck, at: Vector2) -> void:
	var id := d.id
	_menu_start()
	_menu_head(d.name)
	_menu_item(tr("Open"), _open.bind(id))
	_menu_item(tr("Rename"), _ask_rename.bind("deck", id))
	_menu_item(tr("Move to…"), func() -> void: _open_move_menu(id, at))
	if _sort == "manual" and _by_folder and _query.strip_edges() == "":
		var ids := _folder_order(_folder_of(d))
		var i := ids.find(id)
		if i > 0:
			_menu_item(tr("Move up"), _move_step.bind(id, -1))
		if i >= 0 and i < ids.size() - 1:
			_menu_item(tr("Move down"), _move_step.bind(id, 1))
	_menu_item(tr("Open a draft"), open_cube_draft.bind(id))
	_menu.add_separator()
	_menu_item(tr("Delete cube"), delete_deck.bind(id))
	_menu_show(at)


## "Open a draft" da un cube: tavolo Draft privato con quel cube (Shell).
func open_cube_draft(id: String) -> void:
	var d := _find(id)
	if d != null and shell != null and shell.has_method("open_cube_draft"):
		shell.open_cube_draft(id, d.name)


func _folder_of(d: Deck) -> String:
	for f in _folders():
		if f["id"] == d.folder_id:
			return d.folder_id
	return ""


func _open_move_menu(id: String, at: Vector2) -> void:
	var d := _find(id)
	if d == null:
		return
	_menu_start()
	_menu_head(tr("Move %s to") % d.name)
	var tree := folder_tree(_folders())
	var order: Array = []
	var walk := func(pid: String, me: Callable) -> void:
		for f in tree.get(pid, []):
			order.append(f)
			me.call(f["id"], me)
	walk.call("", walk)
	var cur := _folder_of(d)
	for f in order:
		_menu_item(folder_path(f["id"], _folders()), move_deck.bind(id, f["id"]), 1 if cur == f["id"] else 0)
	_menu_item(tr("Not in a folder"), move_deck.bind(id, ""), 1 if cur == "" else 0)
	_menu_show(at)


## "Set format…": il selettore con i formati del sito e del server e i tre recenti (`Ue`).
func _open_format_menu(id: String, _at: Vector2) -> void:
	var d := _find(id)
	if d == null:
		return
	if _svc() != null and _svc().has_method("format_catalog"):
		DeckEditor._catalog_then(decks, _show_format_picker.bind(id))
	else:
		_show_format_picker([], id)


func _show_format_picker(server: Array, id: String) -> void:
	var d := _find(id)
	if d == null or not is_inside_tree():
		return
	_format_target = id
	_format_picker.open_picker(FormatChoices.choices(server), _format_label(d),
			FormatChoices.recent(_items(), server), tr("Format of %s") % d.name)


func _on_format_picked(label: String) -> void:
	var d := _find(_format_target)
	if d == null:
		return
	if label == "":
		set_deck_format(d.id, d.format, "")
		return
	var c := FormatChoices.find(FormatChoices.choices(_server_formats()), label)
	if not c.is_empty():
		set_deck_format(d.id, c["bucket"], c["format_id"])


func _server_formats() -> Array:
	return _svc().formats_known() if _svc() != null and _svc().has_method("formats_known") else []


## Nome del formato di un deck, con i nomi del catalogo del server ("" senza formato).
func _format_label(d: Deck) -> String:
	return FormatChoices.deck_label(d.format, d.format_id, _server_formats())


## "Change cover": la griglia d'arte con "Automatic" e le carte del deck.
func _open_cover_menu(id: String, _at: Vector2) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	var full: Deck = await _svc().fetch(id)
	if not is_instance_valid(self):
		return
	if full == null:
		_error(tr("The cards of %s could not be read.") % d.name)
		return
	var cards: Array = []
	for n in full.commanders:
		cards.append({"name": n})
	for c in full.main + full.sideboard:
		cards.append({"name": c.name, "set_code": c.set_code, "collector_number": c.collector_number})
	_cover_target = id
	_art.open_cover(full.name, cards, full.cover if full.cover_chosen else "")


func open_folder_menu(id: String, at: Vector2) -> void:
	var f := _folder(id)
	if f.is_empty():
		return
	_menu_start()
	_menu_head(f["name"])
	_menu_item(tr("New cube here") if _kind == "cube" else tr("New deck here"), new_deck.bind(id))
	_menu_item(tr("New folder inside"), new_folder.bind(id))
	_menu_item(tr("Rename"), _ask_rename.bind("folder", id))
	_menu_item(tr("Move to…"), func() -> void: _open_folder_move_menu(id, at))
	_menu.add_separator()
	_menu_item(tr("Delete folder"), delete_folder.bind(id))
	_menu_show(at)


func _open_folder_move_menu(id: String, at: Vector2) -> void:
	var f := _folder(id)
	if f.is_empty():
		return
	var inside := subtree(id, folder_tree(_folders()))
	_menu_start()
	_menu_head(tr("Move %s into") % f["name"])
	_menu_item(tr("Top level"), move_folder.bind(id, ""), 1 if f["parent_id"] == "" else 0)
	for o in _folders():
		if not inside.has(o["id"]):
			_menu_item(folder_path(o["id"], _folders()), move_folder.bind(id, o["id"]),
					1 if f["parent_id"] == o["id"] else 0)
	_menu_show(at)


# --- azioni -------------------------------------------------------------------------------------

func _find(id: String) -> Deck:
	for d in _items():
		if d.id == id:
			return d
	return null


func _folder(id: String) -> Dictionary:
	for f in _folders():
		if f["id"] == id:
			return f
	return {}


## Toast della Shell attraverso `DeckToasts`: gli "Undo" non dipendono dalla schermata.
func _toast(text: String, undo: Callable = Callable(), secs: float = 5.0) -> ShellToast:
	return _toasts().toast(text, undo, secs) if _toasts() != null else null


## Errore di un'azione, con il "Try again in a moment." del sito.
func _error(text: String) -> void:
	if _toasts() != null:
		_toasts().error(text)


## "Undo" che, se fallisce, mostra `fail` (testo del sito).
func _undo(action: Callable, fail: String) -> Callable:
	return _toasts().undo(action, fail) if _toasts() != null else action


func delete_deck(id: String) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	_svc().delete_with_undo(id)
	if _toasts() != null:
		_toasts().deck_deleted(id, d.name)


func delete_folder(id: String) -> void:
	var f := _folder(id)
	if f.is_empty() or _svc() == null:
		return
	var subs := subtree(id, folder_tree(_folders())).size() - 1
	_svc().delete_folder_with_undo(id)
	if _toasts() != null:
		_toasts().folder_deleted(id, f["name"], subs)


func move_deck(id: String, folder_id: String) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	var from := _folder_of(d)
	if from == folder_id:
		return
	if folder_id != "" and _collapsed.has(folder_id):
		toggle_folder(folder_id)
	var name_ := d.name
	var ok: bool = await _svc().move_to_folder(id, folder_id)
	if not is_instance_valid(self):
		return
	if not ok:
		_error(tr("%s could not be moved.") % name_)
		return
	var where := folder_path(folder_id, _folders())
	var text := tr("Moved %s to %s.") % [name_, where] if folder_id != "" else tr("Moved %s to no folder.") % name_
	_toast(text, _undo(_svc().move_to_folder.bind(id, from), tr("%s could not be moved back.") % name_))


func move_folder(id: String, parent_id: String) -> void:
	var f := _folder(id)
	if f.is_empty() or _svc() == null or f["parent_id"] == parent_id:
		return
	var from: String = f["parent_id"]
	var ok: bool = await _svc().move_folder(id, parent_id)
	if not is_instance_valid(self):
		return
	if not ok:
		_error(tr("%s could not be moved.") % f["name"])
		return
	_toast(tr("Moved %s.") % f["name"], _undo(_svc().move_folder.bind(id, from),
			tr("The folder could not be moved back.")))


func _move_step(id: String, step: int) -> void:
	var d := _find(id)
	if d == null:
		return
	var ids := _folder_order(_folder_of(d))
	var i := ids.find(id)
	var j := i + step
	if i < 0 or j < 0 or j >= ids.size():
		return
	ids[i] = ids[j]
	ids[j] = id
	_reorder(d, ids)


func _reorder(d: Deck, ids: Array) -> void:
	var ok: bool = await _svc().reorder(_folder_of(d), ids)
	if is_instance_valid(self) and not ok:
		_error(tr("%s could not be moved.") % d.name)


func set_deck_format(id: String, bucket: String, format_id: String) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	if d.format == bucket and d.format_id == format_id:
		return
	var prev := [d.format, d.format_id]
	var name_ := d.name
	var ok: bool = await _svc().set_format(id, bucket, format_id)
	if not is_instance_valid(self):
		return
	if not ok:
		_error(tr("The format of %s could not be set.") % name_)
		return
	var text := tr("%s is now %s.") % [name_, tr(FormatChoices.deck_label(bucket, format_id, _server_formats()))] if format_id != "" \
			else tr("%s has no format.") % name_
	_toast(text, _undo(_svc().set_format.bind(id, prev[0], prev[1]), tr("The format could not be put back.")))


func set_deck_cover(id: String, cover: Variant) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	var prev: Variant = null
	if d.cover_chosen and d.cover != "":
		prev = {"cardName": d.cover, "setCode": d.cover_set_code if d.cover_set_code != "" else null,
			"collectorNumber": d.cover_collector_number if d.cover_collector_number != "" else null}
	var name_ := d.name
	var ok: bool = await _svc().set_cover(id, cover)
	if not is_instance_valid(self):
		return
	if not ok:
		_error(tr("The cover of %s could not be changed.") % name_)
		return
	_toast(tr("Changed the cover of %s.") % name_, _undo(_svc().set_cover.bind(id, prev),
			tr("The cover could not be put back.")))


func duplicate_deck(id: String) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	var name_ := d.name
	var new_id: String = await _svc().duplicate_deck(id)
	if not is_instance_valid(self):
		return
	if new_id == "":
		_error(tr("%s could not be duplicated.") % name_)
		return
	_toast(tr("Duplicated %s.") % name_, _svc().delete_with_undo.bind(new_id))


func export_deck(id: String) -> void:
	var d := _find(id)
	if d == null or _svc() == null:
		return
	var full: Deck = await _svc().fetch(id)
	if not is_instance_valid(self):
		return
	if full == null:
		_error(tr("%s could not be read.") % d.name)
		return
	_io.open_export(full)


func export_text() -> String:
	return _io.export_text()


## Nuovo deck "Untitled" (come `/decks/new` del sito), nella cartella `folder_id` se c'è; poi
## l'editor.
func new_deck(folder_id: String) -> void:
	if _svc() == null:
		return
	if _kind == "cube":
		var cid: String = await _svc().create_cube(folder_id)
		if not is_instance_valid(self):
			return
		if cid == "":
			_toast(tr("The cube could not be made."))
			return
		_open(cid)
		return
	var d := Deck.new()
	d.name = "Untitled"
	d.format = "constructed"
	d.folder_id = folder_id
	var id: String = await _svc().create(d)
	if not is_instance_valid(self):
		return
	if id == "":
		# Testo dell'editor del sito per un deck nuovo non creato.
		_toast(tr("The deck did not bind. Try again."))
		return
	_open(id)


## Nuova cartella "New folder" (dentro `parent_id` se c'è), poi il nome, come il sito.
func new_folder(parent_id: String) -> void:
	if _svc() == null:
		return
	if not _by_folder:
		set_by_folder(true)
	if parent_id != "" and _collapsed.has(parent_id):
		toggle_folder(parent_id)
	var id: String = await _svc().create_folder("New folder", parent_id)
	if not is_instance_valid(self):
		return
	if id == "":
		_error(tr("The folder could not be made."))
		return
	_ask_rename("folder", id)


func _ask_rename(kind: String, id: String) -> void:
	var current := ""
	if kind == "deck":
		var d := _find(id)
		if d == null:
			return
		current = d.name
		_rename.title = tr("Rename")
		_rename_edit.max_length = NAME_MAX
		_rename_edit.placeholder_text = tr("Deck name")
	else:
		var f := _folder(id)
		if f.is_empty():
			return
		current = f["name"]
		_rename.title = tr("Rename")
		_rename_edit.max_length = FOLDER_NAME_MAX
		_rename_edit.placeholder_text = tr("Folder name")
	_rename_target = {"kind": kind, "id": id, "old": current}
	_rename_edit.text = current
	_rename.popup_centered()
	_rename_edit.grab_focus()
	_rename_edit.select_all()


func _apply_rename() -> void:
	var t := _rename_target
	_rename_target = {}
	if t.is_empty():
		return
	rename(t["kind"], t["id"], _rename_edit.text)


func rename(kind: String, id: String, new_name: String) -> void:
	var n := new_name.strip_edges()
	if _svc() == null or n == "":
		return
	if kind == "deck":
		var d := _find(id)
		if d == null or d.name == n:
			return
		var old := d.name
		var ok: bool = await _svc().rename(id, n)
		if not is_instance_valid(self):
			return
		if not ok:
			_error(tr("%s could not be renamed.") % old)
			return
		_toast(tr("Renamed to %s.") % n, _undo(_svc().rename.bind(id, old), tr("The old name could not be put back.")))
	else:
		var f := _folder(id)
		if f.is_empty() or f["name"] == n:
			return
		var ok: bool = await _svc().rename_folder(id, n)
		if is_instance_valid(self) and not ok:
			_error(tr("The folder could not be renamed."))


## Azione del menu del deck per nome (test, scorciatoie): open, rename, format, cover, move,
## duplicate, export, delete.
func run_deck_action(id: String, action: String) -> void:
	match action:
		"open":
			_open(id)
		"rename":
			_ask_rename("deck", id)
		"format":
			_open_format_menu(id, Vector2(100, 100))
		"cover":
			_open_cover_menu(id, Vector2(100, 100))
		"move":
			_open_move_menu(id, Vector2(100, 100))
		"duplicate":
			duplicate_deck(id)
		"export":
			export_deck(id)
		"delete":
			delete_deck(id)


# --- legalità dell'elenco -----------------------------------------------------------------------

## Attesa prima della prossima lettura (`bt` di `DecksPage`): solo con `pending > 0`, 2 s·2^(n-1)
## dopo la lettura n, al massimo 60 s; 0 = nessuna.
static func legality_delay(pending: int, reads: int) -> float:
	if pending <= 0:
		return 0.0
	return minf(2.0 * pow(2.0, maxi(0, mini(reads, 16) - 1)), 60.0)


## Chiave della legalità come il sito: id, ultima modifica e formato di ogni deck.
func legality_key() -> String:
	var parts := PackedStringArray()
	for d in _items():
		parts.append("%s@%s@%s" % [d.id, d.updated_at, _format_label(d)])
	return ",".join(parts)


## Problemi del deck `id` nel suo formato (0 se legale, senza formato o non ancora controllato).
func not_legal(id: String) -> int:
	var d := _find(id)
	if d == null or _kind == "cube" or _format_label(d) == "":
		return 0
	var v: Variant = (_legal_data.get("verdicts", {}) as Dictionary).get(id)
	if not v is Dictionary or v.get("legal") != false:
		return 0
	return int(v.get("issues", 0))


## Legge la legalità se i deck sono cambiati (`force`: la rilettura del `refetchInterval`). Una
## lettura alla volta; solo se almeno un deck ha un formato, come il sito.
func refresh_legality(force: bool = false) -> void:
	if _kind == "cube" or _svc() == null or not _svc().has_method("library_legality") or _list_loading:
		return
	if not _items().any(func(d: Deck) -> bool: return _format_label(d) != ""):
		_legal_timer.stop()
		return
	var key := legality_key()
	if key == _legal_key and not force:
		return
	if _legal_busy:
		_legal_again = true
		return
	if key != _legal_key:
		_legal_updates = 0
		_legal_timer.stop()
	_legal_busy = true
	var data: Variant = await _svc().library_legality(key, force)
	if not is_instance_valid(self):
		return
	_legal_busy = false
	if data == null and force and key == _legal_key and int(_legal_data.get("pending", 0)) > 0 and is_inside_tree():
		# Rilettura fallita con verifiche in corso: si riprova con lo stesso ritardo.
		_legal_timer.start(legality_delay(int(_legal_data["pending"]), _legal_updates))
	if data is Dictionary:
		_legal_key = key
		_legal_updates += 1
		var changed: bool = JSON.stringify(data.get("verdicts", {})) != JSON.stringify(_legal_data.get("verdicts", {}))
		_legal_data = data
		if changed:
			_render()
		var wait := legality_delay(int(data.get("pending", 0)), _legal_updates)
		if wait > 0.0 and is_inside_tree():
			_legal_timer.start(wait)
	if _legal_again:
		_legal_again = false
		refresh_legality()
