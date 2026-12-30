class_name CardSearchPanel
extends VBoxContainer
## Colonna di ricerca dell'editor (mockup b7c2, a sinistra): il campo "Add a card by name", i
## filtri per colore W U B R G C, le schede "Main" e "Sideboard" e i risultati come immagini, due
## per riga. Un clic aggiunge una copia alla zona della scheda; si può anche trascinare una carta
## su una pila (main) o sulla sideboard.
##
## Le richieste passano solo da `CardSearch.search` (stessi ritardi dell'autocompletamento del
## sito, U6): il campo non chiama anche `autocomplete`, che raddoppierebbe le richieste. Il filtro
## per colore si applica qui sui nomi già arrivati, con i dati di `CardCatalog` (U7): cambiare
## colore non chiede nulla al server.

signal card_added(card_name: String, zone: String)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
## Colori dei filtri del mockup (`.pip`), con i nomi del sito.
const PIPS := [["W", "#f4ecd0", "White"], ["U", "#7ab8f0", "Blue"], ["B", "#9a8aa8", "Black"],
	["R", "#f08a6a", "Red"], ["G", "#7fcf6f", "Green"], ["C", "#c8bfae", "Colorless"]]
const COLS := 2
const GAP := 8

## Iniettabili: `search` (`search(q, colors)`, segnali `results`, `failed`), `catalog` (`info`,
## `request`, `texture`, `is_pending`, segnali `texture_ready`, `info_ready`), `draft`.
var search: Node = null
var catalog: Node = null
var draft: DeckDraft = null

var zone := "main"
var _colors: Array = []
var _query := ""
## Copie da aggiungere per clic: "4 Lightning Bolt" ne aggiunge 4 (`an` del sito, da 1 a 99).
var _copies := 1
var _names: Array = []
var _waiting := false
var _error := ""

var _field: LineEdit
var _pips: Dictionary = {}
var _zones: Dictionary = {}
var _scroll: ScrollContainer
var _grid: GridContainer
var _note: Label
var _tiles: Dictionary = {} # nome -> TextureRect


func _init() -> void:
	add_theme_constant_override("separation", 10)
	_field = LineEdit.new()
	_field.placeholder_text = tr("Add a card, e.g. 4 Lightning Bolt")
	_field.tooltip_text = tr("Add a card by name")
	_field.clear_button_enabled = true
	_field.add_theme_font_size_override("font_size", 14)
	_field.add_theme_color_override("font_color", INK)
	var fs := DeckDialog.field_style(true)
	fs.shadow_color = Color(GOLD, 0.25)
	fs.shadow_size = 6
	_field.add_theme_stylebox_override("normal", fs)
	_field.add_theme_stylebox_override("focus", fs)
	_field.text_changed.connect(set_query)
	add_child(_field)
	var pips := HBoxContainer.new()
	pips.add_theme_constant_override("separation", 5)
	add_child(pips)
	for p in PIPS:
		pips.add_child(_pip(p[0], Color(p[1]), p[2]))
	add_child(DeckDialog.segment([["main", tr("Main")], ["sideboard", tr("Sideboard")]], _zones, set_zone))
	DeckDialog.set_segment(_zones, zone)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.resized.connect(_fit)
	add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = COLS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", GAP)
	_grid.add_theme_constant_override("v_separation", GAP)
	_scroll.add_child(_grid)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.add_theme_font_override("font", PlayScreen.inter(500))
	_note.add_theme_font_size_override("font_size", 13)
	_note.add_theme_color_override("font_color", DIM)
	add_child(_note)


func _ready() -> void:
	if search != null:
		if search.has_signal("results"):
			search.results.connect(_on_results)
		if search.has_signal("failed"):
			search.failed.connect(_on_failed)
	if catalog != null:
		if catalog.has_signal("info_ready"):
			catalog.info_ready.connect(_on_info_ready)
		if catalog.has_signal("texture_ready"):
			catalog.texture_ready.connect(_on_texture_ready)
	_render()


func _pip(code: String, c: Color, tip: String) -> Button:
	var b := Button.new()
	b.text = code
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tr(tip)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(28, 28)
	b.add_theme_font_override("font", PlayScreen.inter(800))
	b.add_theme_font_size_override("font_size", 13)
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(k, Color("#1a1006"))
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		var s := StyleBoxFlat.new()
		var on: bool = st in ["pressed", "hover_pressed"]
		s.bg_color = Color(c, 1.0 if on else (0.6 if st == "hover" else 0.42))
		s.set_corner_radius_all(999)
		s.border_color = GOLD
		s.set_border_width_all(2 if on else 0)
		b.add_theme_stylebox_override(st, s)
	b.toggled.connect(func(on: bool) -> void: _toggle_color(code, on))
	_pips[code] = b
	return b


# --- stato --------------------------------------------------------------------------------------

## Testo della ricerca (come scrivere nel campo): una sola richiesta per pausa di scrittura.
func set_query(q: String) -> void:
	if _field.text != q:
		_field.text = q
	var parsed := split_count(q)
	_copies = parsed[0]
	q = parsed[1]
	_query = q
	_error = ""
	if q.strip_edges().length() < CardSearch.MIN_CHARS:
		_names = []
		_waiting = false
	else:
		_waiting = true
	if search != null:
		search.search(q, [])
	_render()


## [copie, nome] di un testo come "4 Lightning Bolt" o "4x Bolt" (`an` del sito); senza numero 1.
static func split_count(text: String) -> Array:
	var m := RegEx.create_from_string("(?i)^\\s*(\\d{1,2})\\s*x?\\s+(.+)$").search(text)
	if m == null:
		return [1, text]
	return [clampi(m.get_string(1).to_int(), 1, 99), m.get_string(2).strip_edges()]


func set_zone(z: String) -> void:
	if not z in DeckDraft.ZONES:
		return
	zone = z
	DeckDialog.set_segment(_zones, z)


## Accende o spegne il filtro di un colore ("W", "U", "B", "R", "G", "C").
func set_color(code: String, on: bool) -> void:
	if _pips.has(code):
		(_pips[code] as Button).set_pressed_no_signal(on)
	_toggle_color(code, on)


func _toggle_color(code: String, on: bool) -> void:
	if on and not _colors.has(code):
		_colors.append(code)
	elif not on:
		_colors.erase(code)
	_render()


func colors() -> Array:
	return _colors.duplicate()


func field() -> LineEdit:
	return _field


func pip(code: String) -> Button:
	return _pips.get(code)


func zone_button(z: String) -> Button:
	return _zones.get(z)


func note_text() -> String:
	return _note.text if _note.visible else ""


## Nomi mostrati ora (dopo il filtro per colore).
func shown_names() -> Array:
	if _colors.is_empty():
		return _names.duplicate()
	return _names.filter(func(n: String) -> bool: return CardSearch.matches_colors(_info(n), _colors))


## Un clic sul risultato `card_name`: una copia nella zona della scheda.
func add_card(card_name: String) -> void:
	if draft == null or card_name == "":
		return
	draft.add(card_name, zone, _copies)
	card_added.emit(card_name, zone)


# --- risultati ----------------------------------------------------------------------------------

func _on_results(q: String, names: Array) -> void:
	if q != _query:
		return
	_waiting = false
	_names = names.duplicate()
	if catalog != null and catalog.has_method("request") and not _names.is_empty():
		catalog.request(_names)
	_render()


func _on_failed(q: String, message: String) -> void:
	if q != _query:
		return
	_waiting = false
	_error = message
	_render()


func _on_info_ready(card_name: String) -> void:
	if _names.has(card_name) and not _colors.is_empty():
		_render()


func _on_texture_ready(card_name: String, _size: String) -> void:
	if _tiles.has(card_name):
		var t: TextureRect = _tiles[card_name]
		if is_instance_valid(t):
			t.texture = _texture(card_name)
			_sync_name_label(t)


func _render() -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_tiles.clear()
	var shown := shown_names()
	for n in shown:
		_grid.add_child(_tile(n))
	_fit()
	var q := _query.strip_edges()
	var pending := not _colors.is_empty() and _names.any(func(n: String) -> bool: return _info(n).is_empty() \
			and catalog != null and catalog.has_method("is_pending") and catalog.is_pending(n))
	if _error != "":
		_note.text = _error
		_note.add_theme_color_override("font_color", RED)
	else:
		_note.add_theme_color_override("font_color", DIM)
		if q.length() < CardSearch.MIN_CHARS:
			_note.text = tr("Click a card to add it, or drag it onto a pile or the sideboard. Right-click a card in the deck to change its printing.")
		elif _waiting or (shown.is_empty() and pending):
			_note.text = tr("Searching…")
		elif shown.is_empty():
			_note.text = tr("No card matches “%s”.") % q
		else:
			_note.text = tr("Click to add to the %s, or drag onto a pile.") % (tr("main deck") if zone == "main" else tr("sideboard"))
	_note.visible = _note.text != ""


func _fit() -> void:
	var w := _scroll.size.x - 2.0
	if w <= 0:
		return
	# Solo l'altezza: una larghezza minima allargherebbe la colonna (e di nuovo questo calcolo).
	var tw := floorf((w - GAP * (COLS - 1)) / COLS)
	for c in _grid.get_children():
		(c as Control).custom_minimum_size = Vector2(0, tw * 88.0 / 63.0)


func _tile(card_name: String) -> Control:
	var t := Tile.new()
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.card_name = card_name
	t.panel = self
	t.texture = _texture(card_name)
	t.tooltip_text = card_name
	_tiles[card_name] = t
	_sync_name_label(t)
	return t


func _sync_name_label(t: TextureRect) -> void:
	(t as Tile).show_name = t.texture == null
	t.queue_redraw()


func _texture(card_name: String) -> Texture2D:
	if catalog == null:
		return null
	var tex: Texture2D = catalog.texture(card_name, "normal")
	if catalog.has_method("placeholder") and tex == catalog.placeholder():
		return null
	return tex


func _info(card_name: String) -> Dictionary:
	if catalog == null or not catalog.has_method("info"):
		return {}
	var v: Variant = catalog.info(card_name)
	return v if v is Dictionary else {}


## Un risultato: l'immagine (o il nome finché manca), clic per aggiungere, trascinabile.
class Tile extends TextureRect:
	var card_name := ""
	var panel: CardSearchPanel = null
	var show_name := true
	var _hover := false

	func _init() -> void:
		expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		material = CardView.rounded_material()
		mouse_entered.connect(func() -> void:
			_hover = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_hover = false
			queue_redraw())

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed and panel != null:
			accept_event()
			panel.add_card(card_name)

	func _get_drag_data(_at: Vector2) -> Variant:
		var p := Label.new()
		p.text = card_name
		p.add_theme_font_size_override("font_size", 13)
		p.add_theme_color_override("font_color", GOLD2)
		set_drag_preview(p)
		return {"kind": PileColumn.DRAG_KIND, "name": card_name, "zone": PileColumn.SEARCH_ZONE}

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		if show_name:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color("#2a2218")
			sb.border_color = Color(1, 1, 1, 0.12)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(8)
			draw_style_box(sb, r)
			var f := PlayScreen.inter(700)
			var fs := 12
			var w := size.x - 12.0
			draw_multiline_string(f, Vector2(6, 18), card_name, HORIZONTAL_ALIGNMENT_LEFT, w, fs, 4, INK)
		if _hover:
			var hb := StyleBoxFlat.new()
			hb.draw_center = false
			hb.border_color = GOLD
			hb.set_border_width_all(2)
			hb.set_corner_radius_all(8)
			draw_style_box(hb, r)
