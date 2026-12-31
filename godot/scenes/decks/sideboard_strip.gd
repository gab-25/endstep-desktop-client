class_name SideboardStrip
extends VBoxContainer
## Sideboard dell'editor (in fondo alla colonna di destra): "Sideboard · 15" e una
## riga per carta con le copie in oro. Al passaggio del mouse una riga mostra − e +. Si trascina
## una carta delle pile qui per metterne una copia in sideboard; una riga trascinata sulle pile
## torna nel main. Con `zone` diverso serve anche per la vista "List" delle pile.

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")


## Riga "4 Faerie Macabre" con − e + al passaggio del mouse; tasto destro: il menu della carta.
class Row extends PanelContainer:
	signal menu_requested(card_name: String, zone: String, at: Vector2)
	var card_name := ""
	var zone := "sideboard"
	var draft: DeckDraft = null
	var _count: Label
	var _name: Label
	var _minus: Button
	var _plus: Button
	var _hot := false

	func _init(c: DeckCard, z: String, d: DeckDraft) -> void:
		card_name = c.name
		zone = z
		draft = d
		mouse_filter = Control.MOUSE_FILTER_PASS
		mouse_default_cursor_shape = Control.CURSOR_DRAG
		var box := HBoxContainer.new()
		box.add_theme_constant_override("separation", 8)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(box)
		_count = _label(13, GOLD2, 700)
		_count.custom_minimum_size = Vector2(18, 0)
		box.add_child(_count)
		_name = _label(13, INK, 500)
		_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_name.clip_text = true
		_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_name.text = c.name
		box.add_child(_name)
		_minus = PileColumn._round_button("−", tr("One fewer"))
		_minus.custom_minimum_size = Vector2(24, 24)
		_minus.add_theme_font_size_override("font_size", 14)
		_minus.pressed.connect(func() -> void:
			if draft != null:
				draft.remove(card_name, zone))
		box.add_child(_minus)
		_plus = PileColumn._round_button("+", tr("One more"))
		_plus.custom_minimum_size = Vector2(24, 24)
		_plus.add_theme_font_size_override("font_size", 14)
		_plus.pressed.connect(func() -> void:
			if draft != null:
				draft.add(card_name, zone))
		box.add_child(_plus)
		# Le righe hanno sempre la stessa altezza, con o senza − e +.
		custom_minimum_size = Vector2(0, 30)
		set_count(c.count)
		_style()
		mouse_entered.connect(set_hot.bind(true))
		mouse_exited.connect(set_hot.bind(false))

	func set_count(n: int) -> void:
		_count.text = str(n)

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			accept_event()
			menu_requested.emit(card_name, zone, get_global_mouse_position())

	func set_hot(on: bool) -> void:
		_hot = on
		_minus.visible = on and draft != null
		_plus.visible = on and draft != null
		_style()

	func minus_button() -> Button:
		return _minus

	func plus_button() -> Button:
		return _plus

	func _style() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.06 if _hot else 0.0)
		sb.set_corner_radius_all(5)
		sb.content_margin_left = 6
		sb.content_margin_right = 4
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		add_theme_stylebox_override("panel", sb)

	func _get_drag_data(_at: Vector2) -> Variant:
		if draft == null:
			return null
		var l := Label.new()
		l.text = card_name
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", GOLD2)
		set_drag_preview(l)
		return {"kind": PileColumn.DRAG_KIND, "name": card_name, "zone": zone}

	func _label(size: int, color: Color, weight: int) -> Label:
		var l := Label.new()
		l.add_theme_font_override("font", PlayScreen.inter(weight))
		l.add_theme_font_size_override("font_size", size)
		l.add_theme_color_override("font_color", color)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return l


## Tasto destro su una riga (Task 18).
signal card_menu(card_name: String, zone: String, at: Vector2)

var draft: DeckDraft = null
## Titolo con il conto (`%d`); vuoto = "Sideboard · %d" dell'editor.
var title_format := ""

var _title: Label
var _empty: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _rows: Dictionary = {} # nome -> Row
var _order: Array = []
var _hot := ""
var _drop_hint := false


func _init() -> void:
	add_theme_constant_override("separation", 6)
	mouse_filter = Control.MOUSE_FILTER_PASS
	_title = Label.new()
	_title.add_theme_font_override("font", PlayScreen.inter(700))
	_title.add_theme_font_size_override("font_size", 12)
	_title.add_theme_color_override("font_color", DIM)
	add_child(_title)
	_empty = Label.new()
	_empty.text = tr("Drag a card here to put it in the sideboard.")
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.add_theme_font_size_override("font_size", 13)
	_empty.add_theme_color_override("font_color", DIM)
	add_child(_empty)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_scroll)
	_rows_box = VBoxContainer.new()
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 1)
	_rows_box.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.add_child(_rows_box)
	for c: Control in [_title, _empty, _scroll, _rows_box]:
		c.set_drag_forwarding(Callable(), _can_drop_data, _drop_data)


## Rilegge le carte della bozza: aggiorna le copie se le righe sono le stesse, altrimenti le rifà.
func refresh() -> void:
	var list: Array[DeckCard] = draft.cards("sideboard") if draft != null else ([] as Array[DeckCard])
	_title.text = title_text()
	_empty.visible = list.is_empty()
	var names := list.map(func(c: DeckCard) -> String: return c.name)
	if names == _order:
		for c in list:
			(_rows[c.name] as Row).set_count(_copies(list, c.name))
		return
	_order = names
	for r in _rows.values():
		_rows_box.remove_child(r)
		r.queue_free()
	_rows.clear()
	for c in list:
		if _rows.has(c.name):
			_rows[c.name].set_count(_copies(list, c.name))
			continue
		var row := Row.new(c, "sideboard", draft)
		row.set_count(_copies(list, c.name))
		row.set_drag_forwarding(row._get_drag_data, _can_drop_data, _drop_data)
		row.mouse_entered.connect(func() -> void: _hot = row.card_name)
		row.menu_requested.connect(func(n: String, z: String, at: Vector2) -> void: card_menu.emit(n, z, at))
		_rows[c.name] = row
		_rows_box.add_child(row)
	if _hot != "" and _rows.has(_hot):
		_rows[_hot].set_hot(true)


func title_text() -> String:
	var fmt := title_format if title_format != "" else "Sideboard · %d"
	return tr(fmt) % (draft.count("sideboard") if draft != null else 0)


func row(card_name: String) -> Row:
	return _rows.get(card_name)


## Come il passaggio del mouse sulla riga (test).
func hover_row(card_name: String) -> void:
	for n in _rows:
		_rows[n].set_hot(n == card_name)
	_hot = card_name


func plus_button() -> Button:
	return _rows[_hot].plus_button() if _rows.has(_hot) else null


func minus_button() -> Button:
	return _rows[_hot].minus_button() if _rows.has(_hot) else null


func drag_data(card_name: String) -> Dictionary:
	return {"kind": PileColumn.DRAG_KIND, "name": card_name, "zone": "sideboard"}


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	var ok: bool = PileColumn.can_take(data) and data["zone"] != "sideboard"
	_set_drop_hint(ok)
	return ok


func _drop_data(_at: Vector2, data: Variant) -> void:
	_set_drop_hint(false)
	PileColumn.take(data, "sideboard", draft)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END or what == NOTIFICATION_MOUSE_EXIT:
		_set_drop_hint(false)


func _set_drop_hint(on: bool) -> void:
	if on == _drop_hint:
		return
	_drop_hint = on
	_title.add_theme_color_override("font_color", GOLD2 if on else DIM)
	queue_redraw()


func _draw() -> void:
	if _drop_hint:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(GOLD, 0.08)
		sb.border_color = Color(GOLD, 0.7)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(8)
		draw_style_box(sb, Rect2(Vector2(-6, -4), size + Vector2(12, 8)))


static func _copies(list: Array[DeckCard], card_name: String) -> int:
	var n := 0
	for c in list:
		if c.name == card_name:
			n += c.count
	return n
