class_name CardSearchPanel
extends VBoxContainer
## Colonna di ricerca dell'editor (a sinistra): il campo "Add a card by name", i
## filtri per colore W U B R G C, le schede "Main" e "Sideboard" e i risultati come immagini, due
## per riga. Un clic aggiunge una copia alla zona della scheda; si può anche trascinare una carta
## su una pila (main) o sulla sideboard.
##
## Le richieste passano solo da `CardSearch.search` (stessi ritardi dell'autocompletamento del
## sito, U6): il campo non chiama anche `autocomplete`, che raddoppierebbe le richieste. Il filtro
## per colore si applica qui sui nomi già arrivati, con i dati di `CardCatalog` (U7): cambiare
## colore non chiede nulla al server.
##
## Con il catalogo locale pronto (`LocalCatalog`, tappa 2) la ricerca è locale: filtri per tipo,
## costo di mana e testo delle regole, colori e limite al formato del mazzo, anche senza nome.
## Finché il catalogo non è pronto quei controlli sono disabilitati e la ricerca va come sopra.

signal card_added(card_name: String, zone: String)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
## Colori dei filtri, con i nomi del sito.
const PIPS := [["W", "#f4ecd0", "White"], ["U", "#7ab8f0", "Blue"], ["B", "#9a8aa8", "Black"],
	["R", "#f08a6a", "Red"], ["G", "#7fcf6f", "Green"], ["C", "#c8bfae", "Colorless"]]
const COLS := 2
## Tipi del filtro: chiave per il core ("" = qualsiasi) ed etichetta.
const TYPES := [["", "Any type"], ["creature", "Creature"], ["instant", "Instant"], ["sorcery", "Sorcery"],
	["artifact", "Artifact"], ["enchantment", "Enchantment"], ["planeswalker", "Planeswalker"], ["land", "Land"],
	["battle", "Battle"]]
## Bottoni del costo: da 0 a 7, l'ultimo vale "7+".
const MAX_COST := 7
const GAP := 8

## Iniettabili: `search` (`search(q, colors)`, segnali `results`, `failed`), `catalog` (`info`,
## `request`, `texture`, `is_pending`, segnali `texture_ready`, `info_ready`), `draft`, `local`
## (`state`, `is_ready`, `search`, segnale `state_changed`; senza, l'autoload `LocalCatalog`).
var search: Node = null
var catalog: Node = null
var local: Node = null
var draft: DeckDraft = null:
	set(v):
		if draft != null and draft.changed.is_connected(_on_draft_changed):
			draft.changed.disconnect(_on_draft_changed)
		draft = v
		if draft != null:
			draft.changed.connect(_on_draft_changed)
		if is_node_ready():
			_on_draft_changed()

var zone := "main"
var _colors: Array = []
var _query := ""
## Copie da aggiungere per clic: "4 Lightning Bolt" ne aggiunge 4 (`an` del sito, da 1 a 99).
var _copies := 1
var _names: Array = []
var _waiting := false
var _error := ""
var _kind := ""
var _costs: Array = []
var _text := ""
var _format_limit := true
var _format_id := ""
var _total := 0
var _local_mode := false

var _field: LineEdit
var _pips: Dictionary = {}
var _zones: Dictionary = {}
var _scroll: ScrollContainer
var _grid: GridContainer
var _note: Label
var _tiles: Dictionary = {} # nome -> TextureRect
var _kind_btn: OptionButton
var _cost_btns: Dictionary = {} # costo -> Button
var _text_field: LineEdit
var _format_box: CheckBox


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
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pips.add_child(gap)
	_kind_btn = OptionButton.new()
	for t in TYPES:
		_kind_btn.add_item(tr(t[1]))
	_kind_btn.tooltip_text = tr("Card type")
	_kind_btn.focus_mode = Control.FOCUS_NONE
	_kind_btn.add_theme_font_size_override("font_size", 13)
	_kind_btn.item_selected.connect(func(i: int) -> void: set_kind(TYPES[i][0]))
	pips.add_child(_kind_btn)
	var costs := HBoxContainer.new()
	costs.add_theme_constant_override("separation", 4)
	add_child(costs)
	var cl := Label.new()
	cl.text = tr("Cost")
	cl.add_theme_font_override("font", PlayScreen.inter(600))
	cl.add_theme_font_size_override("font_size", 13)
	cl.add_theme_color_override("font_color", DIM)
	costs.add_child(cl)
	for c in MAX_COST + 1:
		costs.add_child(_cost_button(c))
	_text_field = LineEdit.new()
	_text_field.placeholder_text = tr("Rules text")
	_text_field.tooltip_text = tr("Find cards whose rules text contains these words")
	_text_field.clear_button_enabled = true
	_text_field.add_theme_font_size_override("font_size", 13)
	_text_field.add_theme_color_override("font_color", INK)
	_text_field.add_theme_stylebox_override("normal", DeckDialog.field_style(false))
	_text_field.add_theme_stylebox_override("focus", DeckDialog.field_style(true))
	_text_field.text_changed.connect(set_text)
	add_child(_text_field)
	_format_box = CheckBox.new()
	_format_box.button_pressed = true
	_format_box.focus_mode = Control.FOCUS_NONE
	_format_box.add_theme_font_size_override("font_size", 13)
	_format_box.add_theme_color_override("font_color", INK)
	_format_box.visible = false
	_format_box.toggled.connect(set_format_limit)
	add_child(_format_box)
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
	if search != null and search.has_signal("local_results"):
		search.local_results.connect(_on_local_results)
	if local == null:
		local = get_node_or_null("/root/LocalCatalog")
	if local != null and local.has_signal("state_changed"):
		local.state_changed.connect(_on_local_state)
	_format_id = _deck_format_id()
	_sync_mode()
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


func _cost_button(c: int) -> Button:
	var b := Button.new()
	b.text = "%d+" % c if c == MAX_COST else str(c)
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tr("Mana value %s") % b.text
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(28, 26)
	b.add_theme_font_override("font", PlayScreen.inter(700))
	b.add_theme_font_size_override("font_size", 12)
	for k in ["font_color", "font_hover_color"]:
		b.add_theme_color_override(k, INK)
	for k in ["font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(k, Color("#1a1006"))
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		var s := StyleBoxFlat.new()
		var on: bool = st in ["pressed", "hover_pressed"]
		s.bg_color = GOLD if on else Color(1, 1, 1, 0.1 if st == "hover" else 0.05)
		s.set_corner_radius_all(6)
		s.border_color = Color(1, 1, 1, 0.16)
		s.set_border_width_all(0 if on else 1)
		b.add_theme_stylebox_override(st, s)
	b.toggled.connect(func(on: bool) -> void: _toggle_cost(c, on))
	_cost_btns[c] = b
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
	_refresh()


## Nuova ricerca con il testo e i filtri attuali: locale con il catalogo pronto, altrimenti dal
## server (nomi, poi filtro colore qui).
func _refresh() -> void:
	_error = ""
	if _local_mode:
		_waiting = LocalCatalogCore.filters_active(_query_filters())
		if not _waiting:
			_names = []
			_total = 0
		search.search_local(_query, filters())
	else:
		if _query.strip_edges().length() < CardSearch.MIN_CHARS:
			_names = []
			_waiting = false
		else:
			_waiting = true
		if search != null:
			search.search(_query, [])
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
	if _local_mode:
		_refresh()
	else:
		_render()


## Tipo del filtro (chiave di `TYPES`, "" = qualsiasi).
func set_kind(kind: String) -> void:
	var i := TYPES.map(func(t: Array) -> String: return t[0]).find(kind)
	if i < 0:
		return
	_kind_btn.select(i)
	_kind = kind
	_refresh()


## Accende o spegne un bottone del costo (0..7, 7 = "7+").
func set_cost(cost: int, on: bool) -> void:
	if _cost_btns.has(cost):
		(_cost_btns[cost] as Button).set_pressed_no_signal(on)
	_toggle_cost(cost, on)


func _toggle_cost(cost: int, on: bool) -> void:
	if on and not _costs.has(cost):
		_costs.append(cost)
	elif not on:
		_costs.erase(cost)
	_costs.sort()
	_refresh()


## Testo delle regole da cercare.
func set_text(t: String) -> void:
	if _text_field.text != t:
		_text_field.text = t
	_text = t
	_refresh()


## Casella "Only cards legal in …".
func set_format_limit(on: bool) -> void:
	_format_box.set_pressed_no_signal(on)
	_format_limit = on
	_refresh()


## Filtri per `CardSearch.search_local` (senza il nome).
func filters() -> Dictionary:
	var fmt := ""
	if _local_mode and _format_limit:
		fmt = LocalCatalogCore.scryfall_format(_format_id)
	return {"colors": _colors.duplicate(), "kind": _kind, "costs": _costs.duplicate(), "text": _text, "format": fmt}


func _query_filters() -> Dictionary:
	var f := filters()
	f["name"] = _query
	return f


## true se i controlli del catalogo locale sono attivi.
func filters_enabled() -> bool:
	return _local_mode


func kind_button() -> OptionButton:
	return _kind_btn


func cost_button(cost: int) -> Button:
	return _cost_btns.get(cost)


func text_field() -> LineEdit:
	return _text_field


func format_box() -> CheckBox:
	return _format_box


func _deck_format_id() -> String:
	if draft == null or draft.deck() == null:
		return ""
	return draft.deck().format_id


## Abilita o disabilita i controlli del catalogo e aggiorna la casella del formato.
func _sync_mode() -> void:
	_local_mode = local != null and local.has_method("is_ready") and local.is_ready() \
			and search != null and search.has_method("search_local")
	_kind_btn.disabled = not _local_mode
	for b in _cost_btns.values():
		(b as Button).disabled = not _local_mode
	_text_field.editable = _local_mode
	var key: String = LocalCatalogCore.scryfall_format(_format_id)
	_format_box.visible = _local_mode and key != ""
	if key != "":
		var bucket := draft.deck().format if draft != null and draft.deck() != null else ""
		_format_box.text = tr("Only cards legal in %s") % tr(Formats.label(bucket, _format_id))


func _on_local_state(_state: String) -> void:
	var was := _local_mode
	_sync_mode()
	if _local_mode != was:
		_refresh()
	else:
		_render()


func _on_draft_changed() -> void:
	var f := _deck_format_id()
	if f == _format_id:
		return
	_format_id = f
	_sync_mode()
	if _local_mode:
		_refresh()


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


## Nomi mostrati ora (dopo il filtro per colore; in locale lo applica già il core).
func shown_names() -> Array:
	if _local_mode or _colors.is_empty():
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
	# In locale una risposta del server partita prima che il catalogo fosse pronto non conta più.
	if q != _query or _local_mode:
		return
	_waiting = false
	_names = names.duplicate()
	if catalog != null and catalog.has_method("request") and not _names.is_empty():
		catalog.request(_names)
	_render()


func _on_local_results(q: String, names: Array, total: int) -> void:
	if q != _query or not _local_mode:
		return
	_waiting = false
	_names = names.duplicate()
	_total = total
	if catalog != null and catalog.has_method("request") and not _names.is_empty():
		catalog.request(_names)
	_render()


func _on_failed(q: String, message: String) -> void:
	if q != _query or _local_mode:
		return
	_waiting = false
	_error = message
	_render()


func _on_info_ready(card_name: String) -> void:
	if not _local_mode and _names.has(card_name) and not _colors.is_empty():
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
	if _local_mode:
		_note.add_theme_color_override("font_color", DIM)
		if not LocalCatalogCore.filters_active(_query_filters()):
			_note.text = tr("Click a card to add it, or drag it onto a pile or the sideboard. Right-click a card in the deck to change its printing.")
		elif _waiting:
			_note.text = tr("Searching…")
		elif shown.is_empty():
			_note.text = tr("No card matches “%s”.") % q if q != "" else tr("No card matches these filters.")
		elif _total > shown.size():
			_note.text = tr("Showing the first %d of %d cards: narrow the filters.") % [shown.size(), _total]
		else:
			_note.text = tr("Click to add to the %s, or drag onto a pile.") % (tr("main deck") if zone == "main" else tr("sideboard"))
		_note.visible = _note.text != ""
		return
	var pending := not _colors.is_empty() and _names.any(func(n: String) -> bool: return _info(n).is_empty() \
			and catalog != null and catalog.has_method("is_pending") and catalog.is_pending(n))
	if _error != "":
		_note.text = _error
		_note.add_theme_color_override("font_color", RED)
	else:
		_note.add_theme_color_override("font_color", DIM)
		var lstate: String = local.state() if local != null and local.has_method("state") else ""
		if q.length() < CardSearch.MIN_CHARS and lstate == "loading":
			_note.text = tr("The card catalog is downloading: type, cost and text filters will be available shortly.")
		elif q.length() < CardSearch.MIN_CHARS and lstate == "unavailable":
			_note.text = tr("Card catalog unavailable: searching card names on the server.")
		elif q.length() < CardSearch.MIN_CHARS:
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
