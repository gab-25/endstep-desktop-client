class_name GameMenu
extends Control
## Menu della partita: bottone "☰" in alto a destra con "Abbandona la gara" e "Abbandona il
## match", ciascuno con una conferma. Non invia nulla: emette i segnali dopo la conferma.

signal concede_game_confirmed()
signal concede_match_confirmed()

const GOLD := Color("#e0a84a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const RED := Color("#ff6a5a")

var _toggle: Button
var _dropdown: PanelContainer
var _game: Button
var _match: Button
var _confirm: Control
var _confirm_text: Label
var _yes: Button
var _no: Button
var _pending := ""
var _notice: Label


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_toggle = Button.new()
	_toggle.text = "☰"
	_toggle.tooltip_text = tr("Game menu")
	_toggle.custom_minimum_size = Vector2(44, 40)
	_toggle.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_toggle.offset_left = -56
	_toggle.offset_right = -12
	_toggle.offset_top = 12
	_toggle.offset_bottom = 52
	_toggle.pressed.connect(func() -> void: _dropdown.visible = not _dropdown.visible)
	add_child(_toggle)
	_dropdown = PanelContainer.new()
	_dropdown.visible = false
	_dropdown.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_dropdown.offset_left = -236
	_dropdown.offset_right = -12
	_dropdown.offset_top = 58
	_dropdown.offset_bottom = 58
	_dropdown.grow_vertical = Control.GROW_DIRECTION_END
	_dropdown.add_theme_stylebox_override("panel", _style(Color("#14100b"), GOLD, 1, 8, 8))
	add_child(_dropdown)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	_dropdown.add_child(col)
	_game = Button.new()
	_game.text = tr("Concede game")
	_game.pressed.connect(_ask.bind("game"))
	col.add_child(_game)
	_match = Button.new()
	_match.text = tr("Concede match")
	_match.pressed.connect(_ask.bind("match"))
	col.add_child(_match)
	_notice = Label.new()
	_notice.visible = false
	_notice.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_notice.offset_left = -380
	_notice.offset_right = -12
	_notice.offset_top = 58
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_notice.add_theme_color_override("font_color", RED)
	add_child(_notice)
	_build_confirm()


func _build_confirm() -> void:
	_confirm = ColorRect.new()
	(_confirm as ColorRect).color = Color(0, 0, 0, 0.6)
	_confirm.visible = false
	_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_confirm)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_confirm.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _style(Color("#14100b"), GOLD, 2, 10, 24))
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	box.custom_minimum_size = Vector2(380, 0)
	panel.add_child(box)
	_confirm_text = Label.new()
	_confirm_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_text.add_theme_font_size_override("font_size", 18)
	_confirm_text.add_theme_color_override("font_color", INK)
	box.add_child(_confirm_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(row)
	_no = Button.new()
	_no.text = tr("Cancel")
	_no.pressed.connect(_close_confirm)
	row.add_child(_no)
	_yes = Button.new()
	_yes.text = tr("Concede")
	_yes.add_theme_color_override("font_color", RED)
	_yes.pressed.connect(_accept)
	row.add_child(_yes)


static func _style(bg: Color, border: Color, bw: int, radius: int, margin: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb


func _ask(which: String) -> void:
	_pending = which
	_dropdown.visible = false
	_confirm_text.text = tr("Concede game? Lose this game. The match continues. This can't be undone.") \
		if which == "game" else tr("Concede match? Forfeit the series. Your opponent wins the match. This can't be undone.")
	_confirm.visible = true


func _input(ev: InputEvent) -> void:
	if _confirm.visible and ev.is_action_pressed("ui_cancel"):
		_close_confirm()
		get_viewport().set_input_as_handled()


func set_game_enabled(on: bool) -> void:
	_game.disabled = not on


func set_match_enabled(on: bool) -> void:
	_match.disabled = not on


func show_notice(text: String) -> void:
	_notice.text = text
	_notice.visible = text != ""
	if text != "" and is_inside_tree():
		var t := text
		get_tree().create_timer(6.0).timeout.connect(func() -> void:
			if is_instance_valid(_notice) and _notice.text == t:
				_notice.visible = false)


func notice_text() -> String:
	return _notice.text if _notice.visible else ""


func _close_confirm() -> void:
	_pending = ""
	_confirm.visible = false


func _accept() -> void:
	var which := _pending
	_close_confirm()
	if which == "game":
		concede_game_confirmed.emit()
	elif which == "match":
		concede_match_confirmed.emit()


## Chiude menu e conferma (fine partita).
func close_all() -> void:
	_dropdown.visible = false
	_close_confirm()


func toggle_button() -> Button:
	return _toggle


func game_button() -> Button:
	return _game


func match_button() -> Button:
	return _match


func confirm_button() -> Button:
	return _yes


func cancel_button() -> Button:
	return _no


func confirm_visible() -> bool:
	return _confirm.visible


func confirm_message() -> String:
	return _confirm_text.text
