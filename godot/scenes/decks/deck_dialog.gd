class_name DeckDialog
extends PopupPanel
## Finestra dei dialoghi del deck builder (Task 18), nello stile dei mockup: fondo scuro, bordo
## oro, titolo in Cinzel con un sottotitolo, un campo di filtro facoltativo, il contenuto e i
## bottoni in fondo (come `Dialog` del sito: `title`, `sub`, `filter`, `actions`). È una `Window`:
## la Shell la chiude quando cambia schermata o parte una partita.

const GOLD := Color("#e0a84a")
const GOLD2 := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")
const GREEN := Color("#7ee06a")
const LINE := Color(1, 1, 1, 0.09)

var _title: Label
var _sub: Label
var _filter: LineEdit
var _body: VBoxContainer
var _actions: HBoxContainer
var _box: VBoxContainer


func _init() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#1c150e")
	sb.border_color = Color(GOLD, 0.5)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.shadow_color = Color(0, 0, 0, 0.8)
	sb.shadow_size = 18
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 18
	sb.content_margin_bottom = 18
	add_theme_stylebox_override("panel", sb)
	transparent_bg = true
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 12)
	add_child(_box)
	_title = Label.new()
	_title.add_theme_font_override("font", PlayScreen.cinzel(700, 1))
	_title.add_theme_font_size_override("font_size", 20)
	_title.add_theme_color_override("font_color", GOLD2)
	_box.add_child(_title)
	_sub = label("", 14, DIM)
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sub.visible = false
	_box.add_child(_sub)
	_filter = LineEdit.new()
	_filter.clear_button_enabled = true
	_filter.add_theme_font_size_override("font_size", 14)
	_filter.add_theme_stylebox_override("normal", field_style(false))
	_filter.add_theme_stylebox_override("focus", field_style(true))
	_filter.visible = false
	_box.add_child(_filter)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 10)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_box.add_child(_body)
	_actions = HBoxContainer.new()
	_actions.add_theme_constant_override("separation", 10)
	_actions.alignment = BoxContainer.ALIGNMENT_END
	_box.add_child(_actions)
	# Le etichette a capo conoscono la loro altezza solo dopo aver avuto una larghezza: la finestra
	# si rimisura a ogni cambio del minimo.
	_box.minimum_size_changed.connect(func() -> void:
		if visible:
			fit_window.call_deferred())


## Larghezza del contenuto (il `width` del `Dialog` del sito, ridotto alla finestra).
func set_width(w: float) -> void:
	_box.custom_minimum_size.x = w


func set_heading(title_text: String, sub: String = "") -> void:
	title = title_text
	_title.text = title_text
	_sub.text = sub
	_sub.visible = sub != ""


func heading() -> String:
	return _title.text


func sub_text() -> String:
	return _sub.text


## Campo di filtro sopra il contenuto ("" lo nasconde).
func set_filter(placeholder: String) -> void:
	_filter.placeholder_text = placeholder
	_filter.tooltip_text = placeholder
	_filter.visible = placeholder != ""


func filter_field() -> LineEdit:
	return _filter


func body() -> VBoxContainer:
	return _body


func actions() -> HBoxContainer:
	return _actions


## Bottone in fondo: "solid" oro, "outline" o "text".
func add_action(text: String, kind: String = "outline") -> Button:
	var b: Button
	match kind:
		"solid":
			b = PlayScreen.gold_button(text, 14, Vector2(20, 7))
		"text":
			b = flat_button(text, 14, GOLD2)
		_:
			b = PlayScreen.ghost_button(text, 14, Vector2(16, 6))
	_actions.add_child(b)
	return b


## Apre al centro della finestra, non più grande di questa. `max_h` (se > 0) limita l'altezza.
func open_centered(max_h: float = 0.0) -> void:
	var vs := view_size()
	_box.custom_minimum_size.x = minf(_box.custom_minimum_size.x, vs.x - 80.0)
	_max_h = max_h
	popup_centered()
	fit_window()
	# Le etichette a capo conoscono la loro altezza solo dopo il primo layout.
	fit_window.call_deferred()


var _max_h := 0.0


## Riporta la finestra alla misura del contenuto (dentro la finestra principale) e la ricentra.
func fit_window() -> void:
	if not visible:
		return
	var vs := view_size()
	var want := get_contents_minimum_size()
	var h := minf(want.y, vs.y - 40.0)
	if _max_h > 0.0:
		h = minf(h, _max_h)
	size = Vector2i(int(minf(want.x, vs.x - 40.0)), int(h))
	position = Vector2i(int((vs.x - size.x) / 2.0), int((vs.y - size.y) / 2.0))


## Misura della finestra principale (1280x720 se non c'è).
static func view_size() -> Vector2:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		return Vector2(tree.root.size)
	return Vector2(1280, 720)


# --- pezzi comuni ------------------------------------------------------------------------------

static func label(text: String, size: int, color: Color, weight: int = 400) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", PlayScreen.inter(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


static func field_style(focus: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.4)
	sb.border_color = GOLD if focus else Color(1, 1, 1, 0.16)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


static func flat_button(text: String, size: int, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", PlayScreen.inter(700))
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", color)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(DIM, 0.6))
	var e := StyleBoxEmpty.new()
	e.content_margin_left = 4
	e.content_margin_right = 4
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, e)
	return b


## Segmento a pillola come quello del mockup (`.seg`): `items` = [[chiave, testo]]; `buttons`
## riceve chiave -> Button; `cb` riceve la chiave.
static func segment(items: Array, buttons: Dictionary, cb: Callable, font_size: int = 13) -> PanelContainer:
	var wrap := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.3)
	sb.border_color = LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(999)
	wrap.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	wrap.add_child(row)
	for it in items:
		var b := Button.new()
		b.text = it[1]
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", PlayScreen.inter(600))
		b.add_theme_font_size_override("font_size", font_size)
		b.add_theme_color_override("font_color", DIM)
		b.add_theme_color_override("font_hover_color", INK)
		b.add_theme_color_override("font_pressed_color", GOLD2)
		b.add_theme_color_override("font_hover_pressed_color", GOLD2)
		for st in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			var s := StyleBoxFlat.new()
			s.bg_color = Color(GOLD, 0.18) if st in ["pressed", "hover_pressed"] else Color(0, 0, 0, 0)
			s.set_corner_radius_all(999)
			s.content_margin_left = 14
			s.content_margin_right = 14
			s.content_margin_top = 4
			s.content_margin_bottom = 5
			b.add_theme_stylebox_override(st, s)
		var key: String = it[0]
		b.pressed.connect(func() -> void: cb.call(key))
		buttons[key] = b
		row.add_child(b)
	return wrap


## Accende il bottone `key` del segmento.
static func set_segment(buttons: Dictionary, key: String) -> void:
	for k in buttons:
		(buttons[k] as Button).set_pressed_no_signal(k == key)
