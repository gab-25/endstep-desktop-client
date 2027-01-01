class_name RatingRangePicker
extends HBoxContainer
## Banda di rating per "Find a match" della run: "Any" (null, il più vicino per primo), i preset
## dell'hub (±100, ±200, ±400) o un valore proprio tra `min` e `max` (`rules.ratingRange`).

signal changed()

var presets: Array = [100, 200, 400]
var min_gap := 25
var max_gap := 1000

var _value: Variant = null
var _valid := true
var _buttons: Dictionary = {}
var _custom: LineEdit


func _init() -> void:
	add_theme_constant_override("separation", 6)


## Rifà i pulsanti con i limiti dell'hub, tenendo il valore scelto.
func setup(rules_range: Dictionary) -> void:
	var p: Variant = rules_range.get("presets")
	if p is Array and not (p as Array).is_empty():
		presets = (p as Array).map(func(x): return int(x))
	if rules_range.get("min") != null:
		min_gap = int(rules_range["min"])
	if rules_range.get("max") != null:
		max_gap = int(rules_range["max"])
	if not _buttons.is_empty() and _buttons.size() == presets.size() + 1:
		_sync()
		return
	for c in get_children():
		c.queue_free()
	_buttons.clear()
	var label := Label.new()
	label.text = tr("Opponents within")
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", PlayScreen.DIM)
	add_child(label)
	_add_button(null, tr("Any"))
	for v in presets:
		_add_button(v, "±%d" % v)
	_custom = LineEdit.new()
	_custom.placeholder_text = tr("Your own gap, %d to %d") % [min_gap, max_gap]
	_custom.custom_minimum_size = Vector2(170, 0)
	_custom.text_changed.connect(set_custom)
	add_child(_custom)
	_sync()


func _add_button(v: Variant, text: String) -> void:
	var b := PlayScreen.ghost_button(text, 12, Vector2(10, 4))
	b.toggle_mode = true
	b.pressed.connect(func() -> void: select(v))
	add_child(b)
	_buttons[str(v)] = b


## Sceglie "Any" (null) o un preset.
func select(v: Variant) -> void:
	_value = null if v == null else int(v)
	_valid = true
	if _custom != null and _custom.text != "":
		_custom.text = ""
	_sync()
	changed.emit()


## Valore proprio scritto dall'utente: valido solo se intero tra `min_gap` e `max_gap`.
func set_custom(text: String) -> void:
	var t := text.strip_edges()
	if _custom != null and _custom.text != text:
		_custom.text = text
	if t == "":
		_valid = true
		_value = null
	elif t.is_valid_int() and int(t) >= min_gap and int(t) <= max_gap:
		_valid = true
		_value = int(t)
	else:
		_valid = false
	_sync()
	changed.emit()


func _sync() -> void:
	var custom := _custom != null and _custom.text.strip_edges() != ""
	for k in _buttons:
		(_buttons[k] as Button).set_pressed_no_signal(not custom and k == str(_value))
	if _custom != null:
		_custom.add_theme_color_override("font_color", PlayScreen.INK if _valid else PlayScreen.RED)


func value() -> Variant:
	return _value


func valid() -> bool:
	return _valid
