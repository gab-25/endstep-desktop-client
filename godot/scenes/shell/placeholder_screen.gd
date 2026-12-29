class_name PlaceholderScreen
extends Control
## Segnaposto di una schermata che arriva in un aggiornamento successivo: titolo, "Coming in a
## later update" e, se serve, un bottone (History: "Open a replay…").

signal action_pressed()

const GOLD2 := Color("#ffd88a")
const DIM := Color("#a99a82")

var _title: Label
var _body: Label
var _action: Button = null


func _init(title: String = "", body: String = "", action_label: String = "") -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	center.add_child(box)
	_title = Label.new()
	_title.text = title
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var f := FontVariation.new()
	f.base_font = preload("res://assets/fonts/Cinzel.ttf")
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 700}
	f.spacing_glyph = 2
	_title.add_theme_font_override("font", f)
	_title.add_theme_font_size_override("font_size", 32)
	_title.add_theme_color_override("font_color", GOLD2)
	box.add_child(_title)
	_body = Label.new()
	_body.text = body
	_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.add_theme_font_size_override("font_size", 16)
	_body.add_theme_color_override("font_color", DIM)
	box.add_child(_body)
	if action_label != "":
		_action = Button.new()
		_action.text = action_label
		_action.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_action.pressed.connect(func() -> void: action_pressed.emit())
		box.add_child(_action)


func title_text() -> String:
	return _title.text


func body_text() -> String:
	return _body.text


## Il bottone, o null se il segnaposto non ne ha.
func action_button() -> Button:
	return _action
