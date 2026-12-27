class_name AbilityMenu
extends PanelContainer
## Menu dei modi di giocare una carta con più `playableAbilities` (es. lancio normale o Bestow).
## Ogni voce mostra descrizione e costo come arrivano dal server. Si chiude con Esc o con un clic
## fuori dal menu.

signal chosen(ability_index: int)
signal dismissed

const GOLD := Color("#e0a84a")
const GOLD_LIGHT := Color("#ffd88a")
const INK := Color("#f3e9d6")
const DIM := Color("#a99a82")
const WIDTH := 380.0

var _title: Label
var _list: VBoxContainer
var _abilities: Array = []
var _anchor := Rect2()


func _init() -> void:
	name = "AbilityMenu"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size.x = WIDTH
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.07, 0.05, 0.97)
	sb.border_color = Color(GOLD, 0.7)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(10)
	sb.shadow_color = Color(0, 0, 0, 0.7)
	sb.shadow_size = 14
	add_theme_stylebox_override("panel", sb)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	add_child(col)
	_title = Label.new()
	_title.add_theme_font_override("font", load("res://assets/fonts/Cinzel.ttf"))
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", GOLD_LIGHT)
	col.add_child(_title)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 4)
	col.add_child(_list)


## `abilities`: [{index, description, cost}] come in cardOptions[].playableAbilities.
## `anchor`: rettangolo globale della carta, il menu si apre sopra (o sotto se non c'è spazio).
func open(card_name: String, abilities: Array, anchor: Rect2) -> void:
	_title.text = card_name
	_abilities = abilities.duplicate()
	_anchor = anchor
	for ch in _list.get_children():
		ch.visible = false
		ch.queue_free()
	for i in _abilities.size():
		var a: Dictionary = _abilities[i] if _abilities[i] is Dictionary else {}
		var b := Button.new()
		b.text = _entry_text(a)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_color_override("font_color", INK)
		b.add_theme_color_override("font_hover_color", GOLD_LIGHT)
		for st in ["normal", "hover", "pressed"]:
			var s := StyleBoxFlat.new()
			s.bg_color = Color(1, 1, 1, 0.04 if st == "normal" else 0.1)
			s.border_color = Color(1, 1, 1, 0.1) if st == "normal" else Color(GOLD, 0.8)
			s.set_border_width_all(1)
			s.set_corner_radius_all(8)
			s.set_content_margin_all(8)
			b.add_theme_stylebox_override(st, s)
		var idx := i
		b.pressed.connect(func() -> void: choose(idx))
		_list.add_child(b)
	visible = true
	reset_size()
	_place.call_deferred()


func close() -> void:
	if not visible:
		return
	visible = false
	dismissed.emit()


## Sceglie la voce `i` (posizione nell'elenco) ed emette l'`index` del server.
func choose(i: int) -> void:
	if i < 0 or i >= _abilities.size():
		return
	var a: Dictionary = _abilities[i] if _abilities[i] is Dictionary else {}
	visible = false
	chosen.emit(Card.to_int(a.get("index"), i))


func entries() -> Array[String]:
	var out: Array[String] = []
	for a in _abilities:
		out.append(_entry_text(a if a is Dictionary else {}))
	return out


static func _entry_text(a: Dictionary) -> String:
	var d := Card.to_str(a.get("description"))
	var c := Card.to_str(a.get("cost"))
	return d + ("  ·  " + c if c != "" else "")


func _place() -> void:
	if not is_inside_tree():
		return
	var vp := get_viewport_rect().size
	var s := get_combined_minimum_size()
	var pos := Vector2(_anchor.get_center().x - s.x / 2.0, _anchor.position.y - s.y - 8.0)
	if pos.y < 8.0:
		pos.y = _anchor.end.y + 8.0
	pos.x = clampf(pos.x, 8.0, maxf(8.0, vp.x - s.x - 8.0))
	pos.y = clampf(pos.y, 8.0, maxf(8.0, vp.y - s.y - 8.0))
	global_position = pos


func _input(ev: InputEvent) -> void:
	if not visible:
		return
	if ev is InputEventMouseButton and ev.pressed and not get_global_rect().has_point(ev.global_position):
		close()
		get_viewport().set_input_as_handled()
	elif ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
