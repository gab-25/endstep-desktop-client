class_name GameLog
extends VBoxContainer
## Registro della partita apribile: i `message` degli eventi, gli ultimi MAX_LINES.

const MAX_LINES := 200

var expanded: bool = false:
	set(v):
		expanded = v
		if _scroll != null:
			_scroll.visible = v
			_toggle.text = (tr("Game log ▾") if v else tr("Game log ▸"))

var _lines: PackedStringArray = PackedStringArray()
var _toggle: Button
var _scroll: ScrollContainer
var _text: Label


func _init() -> void:
	add_theme_constant_override("separation", 4)
	_toggle = Button.new()
	var tb := StyleBoxFlat.new()
	tb.bg_color = Color(0, 0, 0, 0.45)
	tb.border_color = Color(0.88, 0.66, 0.29, 0.35)
	tb.set_border_width_all(1)
	tb.set_corner_radius_all(6)
	tb.content_margin_left = 8
	tb.content_margin_right = 8
	tb.content_margin_top = 2
	tb.content_margin_bottom = 2
	for st in ["normal", "hover", "pressed", "focus"]:
		_toggle.add_theme_stylebox_override(st, tb)
	_toggle.focus_mode = Control.FOCUS_NONE
	_toggle.size_flags_horizontal = Control.SIZE_SHRINK_END
	_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_toggle.add_theme_font_size_override("font_size", 12)
	_toggle.add_theme_color_override("font_color", Color("#ffd88a"))
	_toggle.pressed.connect(func() -> void: expanded = not expanded)
	add_child(_toggle)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.55)
	sb.border_color = Color(0.88, 0.66, 0.29, 0.35)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(6)
	_scroll.add_theme_stylebox_override("panel", sb)
	add_child(_scroll)
	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.add_theme_font_size_override("font_size", 11)
	_text.add_theme_color_override("font_color", Color("#f3e9d6"))
	_scroll.add_child(_text)
	expanded = false


func add_event(event: Dictionary) -> void:
	var m := Card.to_str(event.get("message"))
	if m != "":
		add_line(m)


func add_line(line: String) -> void:
	_lines.append(line)
	if _lines.size() > MAX_LINES:
		_lines = _lines.slice(_lines.size() - MAX_LINES)
	_text.text = "\n".join(_lines)
	if expanded and is_inside_tree():
		_scroll_to_end.call_deferred()


func clear() -> void:
	_lines = PackedStringArray()
	_text.text = ""


## Bottone "Game log" che apre e chiude il registro.
func toggle_button() -> Button:
	return _toggle


func lines() -> PackedStringArray:
	return _lines


func _scroll_to_end() -> void:
	_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)
