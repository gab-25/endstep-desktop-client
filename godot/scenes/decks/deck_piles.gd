class_name DeckPiles
extends VBoxContainer
## Pile del main dell'editor (colonna centrale). In alto gli strumenti del sito:
## "Layout" (Stacks, Gallery, List), "Group by" (Mana value, Type, Colour, Rarity, Nothing) e
## "Card size". Sotto le pile (`PileColumn`), la galleria o l'elenco. Le scelte si ricordano in
## `Settings` (sezione `deck_editor`), come il `localStorage` del sito.
##
## Dopo una modifica della bozza le pile si aggiornano sul posto se i gruppi e le carte sono gli
## stessi (la carta sotto il mouse resta con − e +), altrimenti si rifanno. Una carta della
## sideboard lasciata su un punto qualsiasi delle pile torna nel main.

signal layout_changed()
## Tasto destro su una carta delle pile (Task 18).
signal card_menu(card_name: String, zone: String, at: Vector2)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const LAYOUTS := [["stacks", "Stacks"], ["gallery", "Gallery"], ["list", "List"]]
const GROUPS := [["cost", "Mana value", "by mana value"], ["type", "Type", "by type"],
	["color", "Colour", "by colour"], ["rarity", "Rarity", "by rarity"], ["none", "Nothing", "No grouping"]]
const CARD_MIN := 90
const CARD_MAX := 200
const CARD_DEFAULT := 128
const PREFS := "deck_editor"

var draft: DeckDraft = null
var settings: Node = null
## Sezione delle preferenze: "deck_editor" (deck) o "cube_editor" (cube, raggruppati per colore).
var settings_key := PREFS
## Callable(nome) -> Texture2D o null.
var texture_of: Callable

var layout := "stacks"
var group_by := "cost"
var card_w := CARD_DEFAULT

var _layout_button: Button
var _group_button: Button
var _size_slider: HSlider
var _scroll: ScrollContainer
var _content: Container
var _menu: PopupMenu
var _menu_kind := ""
var _columns: Array[PileColumn] = []
var _rows: Dictionary = {} # vista List: nome -> Row
var _signature := ""


func _init() -> void:
	add_theme_constant_override("separation", 10)
	mouse_filter = Control.MOUSE_FILTER_PASS
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 8)
	add_child(tools)
	_layout_button = PlayScreen.ghost_button("", 13, Vector2(14, 5))
	_layout_button.tooltip_text = tr("Layout")
	_layout_button.pressed.connect(_open_menu.bind("layout"))
	tools.add_child(_layout_button)
	_group_button = PlayScreen.ghost_button("", 13, Vector2(14, 5))
	_group_button.tooltip_text = tr("Group by")
	_group_button.pressed.connect(_open_menu.bind("group"))
	tools.add_child(_group_button)
	var sl := Label.new()
	sl.text = tr("Card size")
	sl.add_theme_font_size_override("font_size", 13)
	sl.add_theme_color_override("font_color", DIM)
	tools.add_child(sl)
	_size_slider = HSlider.new()
	_size_slider.min_value = CARD_MIN
	_size_slider.max_value = CARD_MAX
	_size_slider.step = 2
	_size_slider.custom_minimum_size = Vector2(110, 0)
	_size_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_size_slider.focus_mode = Control.FOCUS_NONE
	_size_slider.tooltip_text = tr("Card size")
	_style_slider(_size_slider)
	_size_slider.value_changed.connect(_on_size)
	tools.add_child(_size_slider)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.set_drag_forwarding(Callable(), _can_drop_data, _drop_data)
	add_child(_scroll)
	_menu = PopupMenu.new()
	DeckListScreen._style_menu(_menu)
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)


func _ready() -> void:
	_load_prefs()
	_sync_tools()
	render()


func _load_prefs() -> void:
	if settings == null:
		return
	var l: Variant = settings.get_value(settings_key, "layout")
	if l is String and LAYOUTS.any(func(x: Array) -> bool: return x[0] == l):
		layout = l
	var g: Variant = settings.get_value(settings_key, "group")
	if g is String and GROUPS.any(func(x: Array) -> bool: return x[0] == g):
		group_by = g
	var w: Variant = settings.get_value(settings_key, "card_width")
	if (w is int or w is float) and w >= CARD_MIN and w <= CARD_MAX:
		card_w = int(w)


func _save_pref(k: String, v: Variant) -> void:
	if settings != null:
		settings.set_value(settings_key, k, v)


func _sync_tools() -> void:
	for l in LAYOUTS:
		if l[0] == layout:
			_layout_button.text = tr(l[1]) + "  ▾"
	for g in GROUPS:
		if g[0] == group_by:
			_group_button.text = tr(g[2]) + "  ▾"
	_size_slider.set_value_no_signal(card_w)
	_size_slider.editable = layout != "list"


func set_layout(l: String) -> void:
	if l == layout or not LAYOUTS.any(func(x: Array) -> bool: return x[0] == l):
		return
	layout = l
	_save_pref("layout", l)
	_sync_tools()
	render(true)
	layout_changed.emit()


func set_group(g: String) -> void:
	if g == group_by or not GROUPS.any(func(x: Array) -> bool: return x[0] == g):
		return
	group_by = g
	_save_pref("group", g)
	_sync_tools()
	render(true)


func _on_size(v: float) -> void:
	card_w = int(v)
	_save_pref("card_width", card_w)
	for c in _columns:
		c.card_w = card_w
		c.refresh()


func layout_button() -> Button:
	return _layout_button


func group_button() -> Button:
	return _group_button


func size_slider() -> HSlider:
	return _size_slider


func menu() -> PopupMenu:
	return _menu


func _open_menu(kind: String) -> void:
	_menu_kind = kind
	_menu.clear()
	var items: Array = LAYOUTS if kind == "layout" else GROUPS
	_menu.add_separator(tr("Layout") if kind == "layout" else tr("Group by"))
	for i in items.size():
		_menu.add_radio_check_item(tr(items[i][1]), i)
		_menu.set_item_checked(_menu.item_count - 1, items[i][0] == (layout if kind == "layout" else group_by))
	var b := _layout_button if kind == "layout" else _group_button
	var r := b.get_global_rect()
	_menu.reset_size()
	_menu.popup(Rect2i(Vector2i(int(r.position.x), int(r.end.y) + 4), Vector2i.ZERO))


func _on_menu(i: int) -> void:
	if _menu_kind == "layout":
		set_layout(LAYOUTS[i][0])
	else:
		set_group(GROUPS[i][0])


func close_popups() -> void:
	_menu.hide()


# --- contenuto ---

## Colonna (o tessera della galleria) con la carta `card_name`, null se non c'è.
func column_with(card_name: String) -> PileColumn:
	for c in _columns:
		if is_instance_valid(c) and c.has_card(card_name):
			return c
	return null


func columns() -> Array[PileColumn]:
	return _columns


func list_row(card_name: String) -> SideboardStrip.Row:
	return _rows.get(card_name)


## Titoli delle pile mostrate (test e strumenti).
func pile_labels() -> Array:
	return _columns.map(func(c: PileColumn) -> String: return c.label)


func render(force: bool = false) -> void:
	var groups: Array = draft.groups(group_by) if draft != null else []
	var sig := layout + "|" + group_by
	for g in groups:
		sig += "|" + g["key"] + ":" + ",".join(PackedStringArray(g["cards"].map(func(c: DeckCard) -> String: return c.name)))
	if sig == _signature and not force:
		_update(groups)
		return
	_signature = sig
	_rebuild(groups)


func _update(groups: Array) -> void:
	match layout:
		"stacks":
			for i in groups.size():
				_columns[i].cards = groups[i]["cards"]
				_columns[i].refresh()
		"gallery":
			# Una tessera per carta, nello stesso ordine: dopo `replace` le carte sono oggetti nuovi.
			var i := 0
			for g in groups:
				for c in g["cards"]:
					if i < _columns.size():
						_columns[i].cards = [c] as Array[DeckCard]
						_columns[i].refresh()
					i += 1
			_refresh_heads(groups)
		"list":
			for g in groups:
				for c in g["cards"]:
					if _rows.has(c.name):
						_rows[c.name].set_count(c.count)
			_refresh_heads(groups)


func _rebuild(groups: Array) -> void:
	if _content != null:
		_scroll.remove_child(_content)
		_content.queue_free()
	_columns.clear()
	_rows.clear()
	match layout:
		"stacks":
			var box := HBoxContainer.new()
			box.add_theme_constant_override("separation", 14)
			_content = box
			for g in groups:
				box.add_child(_make_column(g, true))
		_:
			var col := VBoxContainer.new()
			col.add_theme_constant_override("separation", 12)
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_content = col
			for g in groups:
				col.add_child(_group_head(g))
				if layout == "gallery":
					var flow := HFlowContainer.new()
					flow.add_theme_constant_override("h_separation", 10)
					flow.add_theme_constant_override("v_separation", 10)
					flow.mouse_filter = Control.MOUSE_FILTER_PASS
					col.add_child(flow)
					for c in g["cards"]:
						flow.add_child(_make_column({"key": g["key"], "label": g["label"],
							"cards": [c] as Array[DeckCard]}, false))
				else:
					var rows := VBoxContainer.new()
					rows.add_theme_constant_override("separation", 1)
					rows.custom_minimum_size = Vector2(320, 0)
					col.add_child(rows)
					for c in g["cards"]:
						var r := SideboardStrip.Row.new(c, "main", draft)
						r.set_drag_forwarding(r._get_drag_data, _can_drop_data, _drop_data)
						r.menu_requested.connect(func(n: String, z: String, at: Vector2) -> void: card_menu.emit(n, z, at))
						rows.add_child(r)
						_rows[c.name] = r
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if layout == "stacks" \
			else ScrollContainer.SCROLL_MODE_DISABLED
	_content.mouse_filter = Control.MOUSE_FILTER_PASS
	_content.set_drag_forwarding(Callable(), _can_drop_data, _drop_data)
	_scroll.add_child(_content)


func _make_column(g: Dictionary, with_heading: bool) -> PileColumn:
	var c := PileColumn.new()
	c.heading = with_heading
	c.draft = draft
	c.texture_of = texture_of
	c.setup(g, card_w)
	c.menu_requested.connect(func(n: String, z: String, at: Vector2) -> void: card_menu.emit(n, z, at))
	_columns.append(c)
	return c


func _group_head(g: Dictionary) -> Control:
	var l := Label.new()
	l.name = "Head_" + str(g["key"]).validate_node_name()
	l.text = "%s  %d" % [tr(g["label"]).to_upper(), DeckDraft.total(g["cards"])]
	l.add_theme_font_override("font", PlayScreen.inter(700))
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", DIM)
	l.set_meta("key", g["key"])
	return l


func _refresh_heads(groups: Array) -> void:
	if _content == null:
		return
	for l in _content.get_children():
		if l is Label and l.has_meta("key"):
			for g in groups:
				if g["key"] == l.get_meta("key"):
					l.text = "%s  %d" % [tr(g["label"]).to_upper(), DeckDraft.total(g["cards"])]


## Ridisegna le immagini arrivate.
func redraw_cards() -> void:
	for c in _columns:
		c.refresh()


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return PileColumn.can_take(data)


func _drop_data(_at: Vector2, data: Variant) -> void:
	PileColumn.take(data, "main", draft)


static func _style_slider(s: HSlider) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.15)
	track.set_corner_radius_all(2)
	track.content_margin_top = 2
	track.content_margin_bottom = 2
	s.add_theme_stylebox_override("slider", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = GOLD
	fill.set_corner_radius_all(2)
	fill.content_margin_top = 2
	fill.content_margin_bottom = 2
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for x in 14:
		for y in 14:
			if Vector2(x + 0.5, y + 0.5).distance_to(Vector2(7, 7)) <= 6.5:
				img.set_pixel(x, y, GOLD2)
	var t := ImageTexture.create_from_image(img)
	s.add_theme_icon_override("grabber", t)
	s.add_theme_icon_override("grabber_highlight", t)
