class_name DeckTile
extends PanelContainer
## Un deck nell'elenco: copertina (`artCrop` della carta di copertina), formato,
## nome, sottotitolo (percorso della cartella e "has <carte>" della ricerca), carte e ultima
## modifica, con "···" per il menu. `mode` "grid" (tessera con la copertina grande) oppure "list"
## (riga con una miniatura). Un clic apre il deck; tasto destro o "···" aprono il menu. Si può
## trascinare su una cartella.

signal open_requested(deck_id: String)
signal menu_requested(deck_id: String, at: Vector2)
## "!" accanto al formato (Task 18): apre il deck con l'elenco dei problemi.
signal issues_requested(deck_id: String)

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const RED := Color("#ff6a5a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const LINE := Color(1, 1, 1, 0.09)
const GRID_COVER_H := 118
const LIST_COVER := Vector2(64, 40)

var deck_id := ""
var mode := "grid"
var cover_name := ""

var _cover: TextureRect
var _fmt: Label
var _flag: Button
var _name: Label
var _sub: Label
var _meta: Label
var _date: Label
var _dots: Button
var _hover := false
var _press := false
var _style_n: StyleBoxFlat
var _style_h: StyleBoxFlat


func _init(m: String = "grid") -> void:
	mode = m
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_style_n = _style(false)
	_style_h = _style(true)
	add_theme_stylebox_override("panel", _style_n)
	mouse_entered.connect(func() -> void: _set_hover(true))
	mouse_exited.connect(func() -> void: _set_hover(false))
	if mode == "grid":
		_build_grid()
	else:
		_build_list()


func _style(hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.078, 0.059, 0.039, 0.85) if mode == "grid" else Color(1, 1, 1, 0.035 if not hover else 0.07)
	sb.border_color = GOLD if hover else LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10 if mode == "grid" else 8)
	if mode == "grid":
		sb.shadow_color = Color(0, 0, 0, 0.45)
		sb.shadow_size = 8
		sb.shadow_offset = Vector2(0, 4)
	else:
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		sb.content_margin_top = 6
		sb.content_margin_bottom = 6
	return sb


func _label(size: int, color: Color, weight: int = 400) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	return l


func _dots_button() -> Button:
	var b := Button.new()
	b.text = "···"
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tr("More for %s") % ""
	b.add_theme_font_size_override("font_size", 16)
	b.add_theme_color_override("font_color", INK)
	b.add_theme_color_override("font_hover_color", GOLD2)
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0.65 if st != "hover" else 0.85)
		sb.set_corner_radius_all(999)
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		sb.content_margin_top = 0
		sb.content_margin_bottom = 2
		b.add_theme_stylebox_override(st, sb)
	b.pressed.connect(func() -> void:
		menu_requested.emit(deck_id, b.get_global_rect().position + Vector2(0, b.size.y)))
	return b


## "!" rosso del sito (`es-lib-flag`) davanti al formato di un deck non legale.
func _flag_button() -> Button:
	var b := Button.new()
	b.text = "!"
	b.focus_mode = Control.FOCUS_NONE
	b.visible = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(20, 20)
	b.add_theme_font_override("font", PlayScreen.inter(800))
	b.add_theme_font_size_override("font_size", 13)
	for k in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(k, Color("#1a1006"))
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = RED if st != "hover" else RED.lightened(0.2)
		sb.set_corner_radius_all(999)
		sb.content_margin_left = 6
		sb.content_margin_right = 6
		b.add_theme_stylebox_override(st, sb)
	b.pressed.connect(func() -> void: issues_requested.emit(deck_id))
	return b


func _fmt_badge() -> Label:
	var l := _label(12, GOLD2, 700)
	l.clip_text = false
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.7)
	sb.border_color = Color(GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 1
	sb.content_margin_bottom = 2
	l.add_theme_stylebox_override("normal", sb)
	return l


func _build_grid() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	var cov := Control.new()
	cov.custom_minimum_size = Vector2(0, GRID_COVER_H)
	cov.clip_contents = true
	cov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(cov)
	_cover = TextureRect.new()
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cov.add_child(_cover)
	var shade := TextureRect.new()
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([Color(0.055, 0.04, 0.027, 0), Color(0.055, 0.04, 0.027, 0), Color(0.055, 0.04, 0.027, 0.92)])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 4
	gt.height = 64
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cov.add_child(shade)
	var fbox := HBoxContainer.new()
	fbox.add_theme_constant_override("separation", 4)
	fbox.anchor_top = 1.0
	fbox.anchor_bottom = 1.0
	fbox.offset_left = 8
	fbox.offset_top = -27
	fbox.offset_bottom = -6
	fbox.grow_vertical = Control.GROW_DIRECTION_BEGIN
	fbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cov.add_child(fbox)
	_flag = _flag_button()
	fbox.add_child(_flag)
	_fmt = _fmt_badge()
	fbox.add_child(_fmt)
	_dots = _dots_button()
	_dots.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_dots.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_dots.offset_left = -44
	_dots.offset_right = -6
	_dots.offset_top = 6
	_dots.offset_bottom = 30
	_dots.modulate.a = 0.0
	cov.add_child(_dots)
	var tx := MarginContainer.new()
	tx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tx.add_theme_constant_override("margin_left", 10)
	tx.add_theme_constant_override("margin_right", 10)
	tx.add_theme_constant_override("margin_top", 7)
	tx.add_theme_constant_override("margin_bottom", 9)
	box.add_child(tx)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 3)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tx.add_child(v)
	_name = _label(14, INK, 700)
	v.add_child(_name)
	_sub = _label(12, DIM)
	v.add_child(_sub)
	var mt := HBoxContainer.new()
	mt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(mt)
	_meta = _label(12, DIM)
	_meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mt.add_child(_meta)
	_date = _label(12, DIM)
	_date.clip_text = false
	_date.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	mt.add_child(_date)


func _build_list() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	var cov := Control.new()
	cov.custom_minimum_size = LIST_COVER
	cov.clip_contents = true
	cov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(cov)
	_cover = TextureRect.new()
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cov.add_child(_cover)
	var main := VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.alignment = BoxContainer.ALIGNMENT_CENTER
	main.add_theme_constant_override("separation", 1)
	main.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(main)
	_name = _label(14, INK, 700)
	main.add_child(_name)
	_sub = _label(12, DIM)
	main.add_child(_sub)
	var fbox := HBoxContainer.new()
	fbox.add_theme_constant_override("separation", 6)
	fbox.custom_minimum_size = Vector2(170, 0)
	fbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(fbox)
	_flag = _flag_button()
	_flag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	fbox.add_child(_flag)
	_fmt = _label(13, INK, 600)
	_fmt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fbox.add_child(_fmt)
	_meta = _label(13, DIM)
	_meta.custom_minimum_size = Vector2(80, 0)
	row.add_child(_meta)
	_date = _label(13, DIM)
	_date.custom_minimum_size = Vector2(96, 0)
	_date.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_date)
	_dots = _dots_button()
	_dots.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_dots)


## `info`: `{format_label, sub, date, not_legal}`; `format_label` "" = "No format"; `not_legal` il
## numero di problemi nel suo formato (0 = legale o non controllato).
func setup(deck: Deck, info: Dictionary) -> void:
	deck_id = deck.id
	cover_name = deck.cover
	_name.text = deck.name
	tooltip_text = deck.name
	var fl: String = info.get("format_label", "")
	_fmt.text = tr(fl) if fl != "" else tr("No format")
	if mode == "grid":
		var none := fl == ""
		var sb: StyleBoxFlat = _fmt.get_theme_stylebox("normal").duplicate()
		sb.border_color = Color(1, 1, 1, 0.2) if none else Color(GOLD, 0.5)
		_fmt.add_theme_stylebox_override("normal", sb)
		_fmt.add_theme_color_override("font_color", DIM if none else GOLD2)
	else:
		_fmt.add_theme_color_override("font_color", DIM if fl == "" else INK)
	var sub: String = info.get("sub", "")
	_sub.text = sub
	_sub.visible = sub != ""
	_meta.text = tr("%d cards") % deck.card_count if deck.card_count != 1 else tr("1 card")
	_date.text = info.get("date", "")
	_dots.tooltip_text = tr("More for %s") % deck.name
	var bad: int = int(info.get("not_legal", 0)) if fl != "" else 0
	_flag.visible = bad > 0
	if bad > 0:
		var it := tr("1 issue") if bad == 1 else tr("%d issues") % bad
		_flag.tooltip_text = tr("%s is not legal in %s, %s. Open and show them") % [deck.name, tr(fl), it]
		if mode == "list":
			_fmt.add_theme_color_override("font_color", Color("#ffb3a8"))


func set_cover(tex: Texture2D) -> void:
	_cover.texture = tex


func name_text() -> String:
	return _name.text


func format_text() -> String:
	return _fmt.text


func meta_text() -> String:
	return _meta.text


func sub_text() -> String:
	return _sub.text


func dots_button() -> Button:
	return _dots


func flag_button() -> Button:
	return _flag


func _set_hover(on: bool) -> void:
	_hover = on
	add_theme_stylebox_override("panel", _style_h if on else _style_n)
	if mode == "grid":
		_dots.modulate.a = 1.0 if on else 0.0


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null:
		return
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_press = true
		elif _press:
			_press = false
			accept_event()
			open_requested.emit(deck_id)
	elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		accept_event()
		menu_requested.emit(deck_id, get_global_mouse_position())


func _get_drag_data(_at: Vector2) -> Variant:
	_press = false
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1c150e")
	sb.border_color = GOLD
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	p.add_theme_stylebox_override("panel", sb)
	var l := _label(13, INK, 700)
	l.text = _name.text
	l.clip_text = false
	p.add_child(l)
	set_drag_preview(p)
	return {"deck_id": deck_id}
